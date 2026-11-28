unit sw.terrain.world;

// 1:1 port of NativeJS/src/terrain/world.js
// Streaming terrain (port of the terrain half of world.rs): a quadtree of
// web-mercator tiles chosen around the camera by screen size, built in a
// pool of Web Workers (role 'terrain', sw.terrain.worker), plus the ground
// queries the flight model needs.
// The tiles are JS objects {state, id (a TTileId), center, radius, gpu,
// heights, water, sea, lastUsed}; the workers' answers too.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.workers, sw.terrain.tilebuild, sw.render.renderer;

type
  // Frustum from a camera-relative view-projection matrix (reverse-Z, infinite far).
  TFrustum = class
  public
    planes: array of TFloatArray;
    constructor Create(m: Variant);
    function sphere(const c: TVec; r: Float): Boolean;
  end;

  // what the camera is over: lat, lon (radians), height, the ground height under it
  TCamGround = record
    clat, clon, calt, gh: Float;
  end;

  TWorld = class
  public
    r: TRenderer;
    maxZoom: Integer;
    // tiles kept (GPU about 1 MB each with imagery, mask and lights): the rest evicted, least recently used first
    maxTiles: Integer;
    lodK: Float;
    // key -> tile
    tiles: Variant;
    frame: Integer;
    inFlight: Integer;
    wanted: Variant;
    draw: Variant;
    done: Variant;
    runways: Variant;
    workers: Variant;
    reqs: Variant;
    reqN: Integer;
    next: Integer;
    // The ocean whose long waves the water's ground rides: a JS object with height(pos), or null
    // (taken from the renderer's ocean if there is none).
    ocean: Variant;
    // o: {maxZoom, maxTiles, workers} (each optional)
    constructor Create(renderer: TRenderer; opts: Variant = nil);
    procedure onMessage(m: Variant);
    // raw elevation (m) at points [[lat, lon], ...] (radians), from the data tiles (a promise)
    function elevAt(points: Variant): Variant;
    // Ask a worker something airfield-related ({type: 'fieldsNear' | 'field', ...}); a promise of its answer.
    function ask(msg: Variant): Variant;
    // Level the ground under an airfield: every worker gets it, and the finest tiles under it are built again.
    procedure addPatch(patch: Variant);
    procedure dropPatch(key: Variant);
    // Runways to level (see tilebuild levelRunways); tiles touching them are rebuilt.
    procedure setRunways(rws: Variant);
    // cam: planet-frame float64 position; viewProj camera-relative. Returns [{gpu, rel}] to draw.
    function update(const cam: TVec; viewProj: Variant): Variant;
    class function tileNear(id: TTileId; const cam: TVec; const c: TCamGround): Variant;
    // true if this tile (or its descendants) covers its area
    function select(id: TTileId; const cam: TVec; const c: TCamGround; fr: TFrustum): Boolean;
    // {h, water, z, sea} of the finest loaded tile at lat/lon (radians), or null
    function terrainGround(lat, lon: Float): Variant;
    // {h, water, z, sea} of the ground at lat/lon (radians); water rides the ocean's long waves
    function ground(lat, lon: Float): Variant;
    // outward unit normal of the ground (port of World::ground_normal)
    function groundNormal(lat, lon: Float): TVec;
    // finest zoom loaded under a point (or null)
    function groundZoom(lat, lon: Float): Variant;
    function loading: Integer;
  end;

implementation

const
  MAX_IN_FLIGHT = 24;
  MAX_TILES = 900;
  UPLOADS_PER_FRAME = 6;

// the earth radius (inside TWorld the field r, the renderer, hides R)
function EARTH_R: Float; begin result := R; end;

function asTile(v: Variant): TTileId;
begin
  asm @result = @v; end;
end;

function asVar(o: TObject): Variant;
begin
  asm @result = @o; end;
end;

{ TFrustum }

constructor TFrustum.Create(m: Variant);
begin
  // rows of the column-major matrix
  var row := function (i: Integer): TFloatArray
    begin
      result := [JNum(m[i]), JNum(m[4 + i]), JNum(m[8 + i]), JNum(m[12 + i])];
    end;
  var r0 := row(0); var r1 := row(1); var r3 := row(3);
  var pl := function (const a: TFloatArray; s: Float): TFloatArray
    begin
      result := [r3[0] + s * a[0], r3[1] + s * a[1], r3[2] + s * a[2], r3[3] + s * a[3]];
    end;
  var ps: array of TFloatArray := [pl(r0, 1), pl(r0, -1), pl(r1, 1), pl(r1, -1)];
  planes := [];
  for var p in ps do
  begin
    var l := Hypot3(p[0], p[1], p[2]);
    planes.Add([p[0] / l, p[1] / l, p[2] / l, p[3] / l]);
  end;
end;

function TFrustum.sphere(const c: TVec; r: Float): Boolean;
begin
  for var p in planes do if p[0] * c[0] + p[1] * c[1] + p[2] * c[2] + p[3] < -r then exit(false);
  result := true;
end;

{ TWorld }

function hwConcurrency: Integer;
begin
  asm @result = (typeof navigator !== 'undefined' && navigator.hardwareConcurrency) || 4; end;
end;

function baseHref: String;
begin
  asm @result = (typeof document !== 'undefined') ? document.baseURI : self.location.href; end;
end;

constructor TWorld.Create(renderer: TRenderer; opts: Variant = nil);
begin
  if IsNullish(opts) then opts := NewObj;
  r := renderer;
  maxZoom := Integer(Coalesce(opts.maxZoom, 18));
  maxTiles := Integer(Coalesce(opts.maxTiles, MAX_TILES));
  var nw := Min(6, Max(2, hwConcurrency - 1));
  if not IsUndef(opts.workers) then nw := Integer(opts.workers);
  lodK := 0.62;
  tiles := NewMap;
  frame := 0;
  inFlight := 0;
  wanted := NewArr;
  draw := NewArr;
  done := NewArr;
  runways := NewArr;
  workers := NewArr;
  reqs := NewMap;
  reqN := 0;
  var me := Self;
  for var i := 0 to nw - 1 do
  begin
    var w := SpawnWorker('terrain');
    var h := procedure (e: Variant) begin me.onMessage(e.data); end;
    var hv: Variant;
    asm @hv = @h; end;
    w.onmessage := hv;
    workers.push(w);
  end;
  next := 0;
  // city lights at night (public/night_lights.bin, fetched in parts by the workers)
  try
    var base := baseHref;
    var lightsUrl, aptsUrl: String;
    asm @lightsUrl = new URL('night_lights.bin', @base).href; @aptsUrl = new URL('airports.tsv.gz', @base).href; end;
    for var i := 0 to ArrLen(workers) - 1 do workers[i].postMessage(O(['type', 'config', 'lights', lightsUrl, 'airports', aptsUrl]));
  except
    // no lights
  end;
  ocean := JNull;
end;

procedure TWorld.onMessage(m: Variant);
begin
  var typ := JStr(m.&type);
  if typ = 'terrain' then
  begin
    inFlight := inFlight - 1;
    done.push(m);
  end else if typ = 'elevAt' then
  begin
    var cb := reqs.get(m.req);
    reqs.delete(m.req);
    if Truthy(cb) then CallFn(cb, m.heights);
  end else if (typ = 'field') or (typ = 'fieldsNear') then
  begin
    var cb := reqs.get(m.req);
    reqs.delete(m.req);
    if Truthy(cb) then CallFn(cb, m);
  end;
end;

function TWorld.elevAt(points: Variant): Variant;
begin
  var me := Self;
  result := NewPromise(procedure (res, rej: Variant)
    begin
      me.reqN := me.reqN + 1;
      var req := me.reqN;
      me.reqs.set(req, res);
      me.workers[0].postMessage(O(['type', 'elevAt', 'req', req, 'points', points]));
    end);
end;

function TWorld.ask(msg: Variant): Variant;
begin
  reqN := reqN + 1;
  var req := reqN;
  var me := Self;
  result := NewPromise(procedure (res, rej: Variant)
    begin
      me.reqs.set(req, res);
      me.workers[req mod ArrLen(me.workers)].postMessage(ObjAssign(ObjAssign(NewObj, msg), O(['req', req])));
    end);
end;

procedure TWorld.addPatch(patch: Variant);
begin
  for var i := 0 to ArrLen(workers) - 1 do workers[i].postMessage(O(['type', 'config', 'patch', patch]));
  var latS := JNum(patch.box[0]); var latN := JNum(patch.box[1]); var lonW := JNum(patch.box[2]); var lonE := JNum(patch.box[3]);
  var es: Variant;
  var tm := tiles;
  asm @es = [...(@tm).entries()]; end;
  for var i := 0 to ArrLen(es) - 1 do
  begin
    var k := es[i][0]; var t := es[i][1];
    if (not SameValue(t.state, 'ready')) or (asTile(t.id).z < 11) then continue;
    var id := asTile(t.id);
    var nw := id.latLon(0, 0); var se := id.latLon(1, 1);
    if (se[0] < latN) and (nw[0] > latS) and (nw[1] < lonE) and (se[1] > lonW) then
    begin
      r.destroyTile(t.gpu);
      tiles.delete(k);
    end;
  end;
end;

procedure TWorld.dropPatch(key: Variant);
begin
  for var i := 0 to ArrLen(workers) - 1 do workers[i].postMessage(O(['type', 'config', 'dropPatch', key]));
end;

function tileTouches(id: TTileId; rw: Variant): Boolean;
begin
  var nw := id.latLon(0, 0); var se := id.latLon(1, 1);
  var latN := nw[0]; var lonW := nw[1]; var latS := se[0]; var lonE := se[1];
  var m := (JNum(rw.hw) + JNum(rw.hl) + 60) / R;
  var a0 := JNum(rw.a[0]); var a1 := JNum(rw.a[1]); var b0 := JNum(rw.b[0]); var b1 := JNum(rw.b[1]);
  var ml := m / Max(Cos(a0), 0.05);
  result := (Min(a0, b0) - m < latN) and (Max(a0, b0) + m > latS) and (Min(a1, b1) - ml < lonE) and (Max(a1, b1) + ml > lonW);
end;

procedure TWorld.setRunways(rws: Variant);
begin
  runways := rws;
  for var i := 0 to ArrLen(workers) - 1 do workers[i].postMessage(O(['type', 'config', 'runways', rws]));
  // drop the finest tiles around them so they are built again, levelled
  var es: Variant;
  var tm := tiles;
  asm @es = [...(@tm).entries()]; end;
  for var i := 0 to ArrLen(es) - 1 do
  begin
    var k := es[i][0]; var t := es[i][1];
    if (not SameValue(t.state, 'ready')) or (asTile(t.id).z < 12) then continue;
    var any := false;
    for var j := 0 to ArrLen(rws) - 1 do if tileTouches(asTile(t.id), rws[j]) then any := true;
    if any then
    begin
      r.destroyTile(t.gpu);
      tiles.delete(k);
    end;
  end;
end;

// ---------------------------------------------------------------- per frame

function TWorld.update(const cam: TVec; viewProj: Variant): Variant;
begin
  frame := frame + 1;
  // take finished tiles off the workers, a few uploads a frame
  var n := UPLOADS_PER_FRAME;
  while (n > 0) and (ArrLen(done) > 0) do
  begin
    n := n - 1;
    var m := done.shift();
    var parts := JStr(m.key).Split('/');
    var id := TTileId.Create(StrToInt(parts[0]), StrToInt(parts[1]), StrToInt(parts[2]));
    if not Truthy(m.ok) then
    begin
      tiles.set(m.key, O(['state', 'failed', 'id', asVar(id), 'lastUsed', frame]));
      continue;
    end;
    var t := m.tile;
    var old := tiles.get(m.key);
    if Truthy(old) and Truthy(old.gpu) then r.destroyTile(old.gpu);
    tiles.set(m.key, O(['state', 'ready', 'id', asVar(id), 'center', t.center, 'radius', t.radius, 'gpu', r.uploadTile(t), 'heights', t.heights,
      'water', t.water, 'sea', t.sea, 'lastUsed', frame]));
  end;

  var fr := TFrustum.Create(viewProj);
  var lla := posToLla(cam);
  var g := terrainGround(lla[0], lla[1]);
  var c: TCamGround;
  c.clat := lla[0]; c.clon := lla[1]; c.calt := lla[2];
  if Truthy(g) then c.gh := JNum(g.h) else c.gh := 0;
  draw := NewArr;
  wanted := NewArr;
  for var x := 0 to 3 do
    for var y := 0 to 3 do select(TTileId.Create(2, x, y), cam, c, fr);

  // ask for the most wanted
  wanted.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
  for var wi := 0 to ArrLen(wanted) - 1 do
  begin
    if inFlight >= MAX_IN_FLIGHT then break;
    var id := asTile(wanted[wi][1]);
    if Truthy(tiles.has(id.key)) then continue;
    tiles.set(id.key, O(['state', 'loading', 'id', asVar(id), 'lastUsed', frame]));
    inFlight := inFlight + 1;
    workers[next mod ArrLen(workers)].postMessage(O(['type', 'terrain', 'z', id.z, 'x', id.x, 'y', id.y]));
    next := next + 1;
  end;
  // forget failed tiles after a while so they are retried, and evict the least recently used beyond the budget
  if (JNum(tiles.size) > maxTiles) or (frame mod 120 = 0) then
  begin
    var es: Variant;
    var tm := tiles;
    var fr0 := frame;
    asm @es = [...(@tm).entries()].filter(([, t]) => t.state !== 'loading' && t.lastUsed < @fr0 - 2).sort((a, b) => a[1].lastUsed - b[1].lastUsed); end;
    var excess := Integer(tiles.size) - maxTiles;
    for var i := 0 to ArrLen(es) - 1 do
    begin
      var k := es[i][0]; var t := es[i][1];
      var stale := SameValue(t.state, 'failed') and (JNum(t.lastUsed) < frame - 600);
      if (excess <= 0) and not stale then continue;
      if Truthy(t.gpu) then r.destroyTile(t.gpu);
      tiles.delete(k);
      excess := excess - 1;
    end;
  end;
  result := NewArr;
  for var i := 0 to ArrLen(draw) - 1 do
  begin
    var t := draw[i];
    result.push(O(['gpu', t.gpu, 'rel', sw.math.sub(TVec(t.center), cam)]));
  end;
end;

class function TWorld.tileNear(id: TTileId; const cam: TVec; const c: TCamGround): Variant;
begin
  var nw := id.latLon(0, 0);
  var se := id.latLon(1, 1);
  var latN := nw[0]; var lonW := nw[1]; var latS := se[0]; var lonE := se[1];
  var dl := c.clon;
  if dl < lonW - PI then dl := dl + 2 * PI
  else if dl > lonE + PI then dl := dl - 2 * PI;
  var near := llaToPos(Max(latS, Min(latN, c.clat)), Max(lonW, Min(lonE, dl)), c.gh);
  var hidden := false;
  if id.z > 2 then
  begin
    var ang := ArcCos(Max(-1, Min(1, dot(normalize(near), normalize(cam)))));
    var horizon := ArcCos(EARTH_R / (EARTH_R + Max(c.calt, 0))) + ArcCos(EARTH_R / (EARTH_R + 9000));
    hidden := ang > horizon;
  end;
  result := Arr([near, hidden]);
end;

function TWorld.select(id: TTileId; const cam: TVec; const c: TCamGround; fr: TFrustum): Boolean;
begin
  var nh := TWorld.tileNear(id, cam, c);
  if Truthy(nh[1]) then exit(true);
  var near := TVec(nh[0]);
  var dist := Max(vlength(sw.math.sub(near, cam)), 1);
  var t := tiles.get(id.key);
  var width := id.widthM;
  if not Truthy(t) then
  begin
    wanted.push(Arr([dist / width, asVar(id)]));
    exit(false);
  end;
  if not SameValue(t.state, 'ready') then exit(false);
  t.lastUsed := frame;
  if (id.z < maxZoom) and (width / dist > lodK) then
  begin
    var kids := id.children;
    var all := true;
    for var k in kids do
    begin
      if Truthy(TWorld.tileNear(k, cam, c)[1]) then continue;
      var kt := tiles.get(k.key);
      if not Truthy(kt) then
      begin
        all := false;
        wanted.push(Arr([dist / width + 0.01, asVar(k)]));
      end else if not SameValue(kt.state, 'ready') then all := false;
    end;
    if all then
    begin
      for var k in kids do select(k, cam, c, fr);
      exit(true);
    end;
  end;
  if fr.sphere(sw.math.sub(TVec(t.center), cam), JNum(t.radius)) then draw.push(t);
  result := true;
end;

// ---------------------------------------------------------------- queries

function TWorld.terrainGround(lat, lon: Float): Variant;
begin
  var mx := FMod(FMod(lonToMercX(lon), 1) + 1, 1); var my := latToMercY(lat);
  for var z := maxZoom downto 2 do
  begin
    var id := TTileId.atMerc(mx, my, z);
    var t := tiles.get(id.key);
    if (not Truthy(t)) or not SameValue(t.state, 'ready') then continue;
    var n := Pow(2, z);
    var u := mx * n - id.x; var v := my * n - id.y;
    var x := Max(0, Min(u * GRID, GRID - 1e-6)); var y := Max(0, Min(v * GRID, GRID - 1e-6));
    var x0 := Floor(x); var y0 := Floor(y);
    var fx := x - x0; var fy := y - y0;
    var HH := t.heights;
    var gg := function (i, j: Integer): Float begin result := JNum(HH[j * GV + i]); end;
    var h := (gg(x0, y0) * (1 - fx) + gg(x0 + 1, y0) * fx) * (1 - fy) + (gg(x0, y0 + 1) * (1 - fx) + gg(x0 + 1, y0 + 1) * fx) * fy;
    var k := Floor(y + 0.5) * GV + Floor(x + 0.5);
    var w := JNum(t.water[k]) = 1;
    var sea: Variant := 0;
    if w and Truthy(t.sea) then sea := t.sea[k];
    exit(O(['h', h, 'water', w, 'z', z, 'sea', sea]));
  end;
  result := JNull;
end;

function TWorld.ground(lat, lon: Float): Variant;
begin
  var g := terrainGround(lat, lon);
  var oc := ocean;
  var ocGpu := r.ocean;
  if Truthy(g) and Truthy(g.water) and (JNum(g.sea) > 0) then
  begin
    var dh := NaN;
    if Truthy(oc) and Truthy(oc.height) then dh := JNum(oc.height(llaToPos(lat, lon, JNum(g.h))))
    else if Assigned(ocGpu) then dh := ocGpu.height(llaToPos(lat, lon, JNum(g.h)));
    if IsFiniteJS(dh) then g.h := JNum(g.h) + dh * JNum(g.sea);
  end;
  result := g;
end;

function TWorld.groundNormal(lat, lon: Float): TVec;
begin
  var p0 := llaToPos(lat, lon, 0);
  var en := enu(p0);
  var east := en[0]; var north := en[1]; var up := en[2];
  var g0 := ground(lat, lon);
  if (not Truthy(g0)) or Truthy(g0.water) then exit(up);
  var eps: Float := 1;
  var dlat := eps / EARTH_R;
  var dlon := eps / (EARTH_R * Max(Cos(lat), 0.05));
  var h0 := JNum(g0.h);
  var slope := function (a, b: Variant): Float
    begin
      var f: Variant := JNull; var bw: Variant := JNull;
      if Truthy(a) then f := JNum(a.h) - h0;
      if Truthy(b) then bw := h0 - JNum(b.h);
      if (not IsNullish(f)) and (Abs(JNum(f)) > 3) then f := JNull;
      if (not IsNullish(bw)) and (Abs(JNum(bw)) > 3) then bw := JNull;
      var s: Float;
      if (not IsNullish(f)) and (not IsNullish(bw)) then s := (0.5 * (JNum(f) + JNum(bw))) / eps
      else if not IsNullish(f) then s := JNum(f) / eps
      else if not IsNullish(bw) then s := JNum(bw) / eps
      else s := 0;
      result := Max(-2, Min(2, s));
    end;
  var dhDe := slope(ground(lat, lon + dlon), ground(lat, lon - dlon));
  var dhDn := slope(ground(lat + dlat, lon), ground(lat - dlat, lon));
  result := normalize(add(add(up, scale(east, -dhDe)), scale(north, -dhDn)));
end;

function TWorld.groundZoom(lat, lon: Float): Variant;
begin
  var g := terrainGround(lat, lon);
  if Truthy(g) then result := g.z else result := JNull;
end;

function TWorld.loading: Integer;
begin
  result := inFlight + ArrLen(done);
end;

end.
