unit sw.detail.build;

// 1:1 port of NativeJS/src/detail/build.js
// One detail tile (port of the core of buildings.rs `build`): the buildings,
// roads, parked cars and trees standing on one DATA_ZOOM map tile, from its
// vector tile, its elevation and its satellite image. Pure (no fetch), so
// the node tests can run it.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.mvt, sw.terrain.tilebuild, sw.detail.buildings, sw.detail.trees, sw.detail.roads;

// id: TTileId (DATA_ZOOM); vt: VecTile (sw.mvt vector); elev: TElevTile or nil;
// atlas: RGBA bytes ATLAS x ATLAS of the tile's satellite image or null.
// opts (JS object or undefined): {buildings = true, trees = true, roads = true, treeDensity = 1,
//   nbr: Map 'z/x/y' -> {vt, elev} of neighbouring tiles, rwys: [[latA, lonA, latB, lonB, width m]]}
// Returns transferable typed arrays (see build.js).
function buildDetail(id: TTileId; vt: Variant; elev: TElevTile; atlas: Variant; opts: Variant): Variant;
// The transferable buffers of a buildDetail result (for postMessage).
function transferables(d: Variant): Variant;

implementation

function isUndef(v: Variant): Boolean;
begin
  asm @result = (@v) === undefined; end;
end;

function optB(opts: Variant; const name: String; def: Boolean): Boolean;
begin
  if not Truthy(opts) or isUndef(opts[name]) then exit(def);
  result := Truthy(opts[name]);
end;

function rgbOf(c: Variant): Integer;
begin
  if not Truthy(c) then exit($b4afa5);
  asm @result = ((Math.round((@c)[0]) & 255) << 16) | ((Math.round((@c)[1]) & 255) << 8) | (Math.round((@c)[2]) & 255); end;
end;

function buildDetail(id: TTileId; vt: Variant; elev: TElevTile; atlas: Variant; opts: Variant): Variant;
begin
  var buildings := optB(opts, 'buildings', true);
  var trees := optB(opts, 'trees', true);
  var roads := optB(opts, 'roads', true);
  var treeDensity: Float := 1;
  var nbr: Variant := null;
  var orwys: Variant := null;
  if Truthy(opts) then
  begin
    if not isUndef(opts.treeDensity) then treeDensity := JNum(opts.treeDensity);
    if not isUndef(opts.nbr) then nbr := opts.nbr;
    orwys := opts.rwys;
  end;
  var ext := JNum(vt.extent);
  var cx := TCtx.Create(id, ext, elev, atlas);
  // no road (and no car) on an airfield's taxiways or aprons, none at all across a runway;
  // opts.rwys: OurAirports' runways near the tile, [[latA, lonA, latB, lonB, width m]] (degrees)
  var rwys := NewArr;
  if Truthy(orwys) then
    for var i := 0 to ArrLen(orwys) - 1 do
    begin
      var r := orwys[i];
      var fa := id.frac((JNum(r[0]) * PI) / 180, (JNum(r[1]) * PI) / 180);
      var fb := id.frac((JNum(r[2]) * PI) / 180, (JNum(r[3]) * PI) / 180);
      rwys.push(O(['a', V2(fa[0] * ext, fa[1] * ext), 'b', V2(fb[0] * ext, fb[1] * ext), 'half', (JNum(r[4]) * 0.5) / cx.unitM]));
    end;
  var hasAero := (Truthy(vt.aeroLines) and (ArrLen(vt.aeroLines) > 0)) or (Truthy(vt.aeroPolys) and (ArrLen(vt.aeroPolys) > 0)) or (ArrLen(rwys) > 0);
  if roads and (ArrLen(vt.roads) > 0) and hasAero then
  begin
    var nr := offPavement(vt, cx.unitM, rwys);
    asm @vt = Object.assign({}, @vt, { roads: @nr }); end;
  end;
  var hoods := neighbourhoods(cx, vt);
  var verts := F32(0); var idx := U32(0); var nMain := 0; var nNear := 0; var radius: Float := 0;
  var footprints := NewArr;
  var built: Variant;
  var m: TMesh := nil;
  if buildings and (ArrLen(vt.buildings) > 0) then
  begin
    var r := buildBuildings(cx, vt, hoods);
    m := r.mesh;
    footprints := r.footprints;
    built := r.built;
  end
  else
  begin
    built := U8(RASTER * RASTER);
    for var i := 0 to ArrLen(vt.buildings) - 1 do mvtRaster(built, RASTER, ext, vt.buildings[i].rings.slice(0, 1), 1);
  end;
  var rd: Variant := null; var parked := F32(0);
  if roads and (ArrLen(vt.roads) > 0) then
  begin
    if m = nil then m := TMesh.Create;
    rd := buildRoads(cx, vt, m, built, nbr);
    parked := parkCars(cx, rd.net, hoods, built);
  end;
  if Assigned(m) and (m.n > 0) then
  begin
    verts := m.f.slice(0, m.n * BV);
    var a := m.idx[0]; var b := m.idx[1]; var c := m.idx[3];
    idx := U32(a.Length + b.Length + c.Length);
    idx.set(a, 0);
    idx.set(b, a.Length);
    idx.set(c, a.Length + b.Length);
    nMain := a.Length;
    nNear := a.Length + b.Length;
    radius := m.radius;
  end;
  var tr := O(['inst', F32(0), 'n', 0]);
  if trees then tr := placeTrees(cx, vt, hoods, built, treeDensity);
  var half := (id.widthM * Sqrt(RT(2))) / 2;
  var rr: Float := 0;
  if Truthy(rd) then rr := JNum(rd.radius);
  radius := Max(Max(radius, half), rr) + 40;

  var nr := 0;
  for var i := 0 to ArrLen(footprints) - 1 do nr := nr + ArrLen(footprints[i].ring);
  var fpMeta := F32(ArrLen(footprints) * FP);
  var fpRing := F32(nr * 2);
  var ro := 0;
  for var i := 0 to ArrLen(footprints) - 1 do
  begin
    var f := footprints[i];
    var anc := f.anchor;
    if not Truthy(anc) then anc := [0, 0, 0];
    fpMeta.set([f.min[0], f.min[1], f.max[0], f.max[1], f.base, f.top, ro, ArrLen(f.ring), anc[0], anc[1], anc[2], rgbOf(f.wall), rgbOf(f.roof)], i * FP);
    for var k := 0 to ArrLen(f.ring) - 1 do
    begin
      var p := f.ring[k];
      fpRing[ro * 2] := p[0];
      fpRing[ro * 2 + 1] := p[1];
      ro := ro + 1;
    end;
  end;
  var netV: Variant;
  if Truthy(rd) then netV := O(['paths', rd.net.paths, 'left', rd.net.left, 'totalLen', rd.net.totalLen])
  else netV := O(['paths', NewArr, 'left', false, 'totalLen', 0]);
  var roadVerts := F32(0); var roadIdx := U32(0);
  if Truthy(rd) then
  begin
    roadVerts := rd.verts;
    roadIdx := rd.idx;
  end;
  result := O(['center', cx.center, 'radius', radius, 'verts', verts, 'idx', idx, 'nMain', nMain, 'nNear', nNear, 'fpMeta', fpMeta, 'fpRing', fpRing,
    'trees', tr.inst, 'nTrees', tr.n, 'roadVerts', roadVerts, 'roadIdx', roadIdx, 'net', netV, 'parked', parked]);
end;

function transferables(d: Variant): Variant;
begin
  asm
    const t = [(@d).verts.buffer, (@d).idx.buffer, (@d).fpMeta.buffer, (@d).fpRing.buffer, (@d).trees.buffer, (@d).roadVerts.buffer, (@d).roadIdx.buffer, (@d).parked.buffer];
    for (const p of (@d).net.paths) t.push(p.pts.buffer, p.cum.buffer);
    @result = t;
  end;
end;

end.
