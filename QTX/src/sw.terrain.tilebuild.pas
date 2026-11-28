unit sw.terrain.tilebuild;

// 1:1 port of NativeJS/src/terrain/tilebuild.js
// Terrain tile construction (port of the core of sources.rs `build_tile`):
// a GRID x GRID mesh of the sphere for one web-mercator tile, heights from
// the AWS Terrarium elevation tiles, satellite imagery as its texture, and
// skirts that hide the cracks between neighbouring tiles of different
// detail. Runs inside a Web Worker (terrain worker); pure functions here so
// node tests can exercise them without fetch. Height grids, masks and vertex
// buffers are typed arrays (Variant), as in the original.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.terrain.geoid, sw.mvt, sw.airfield.level;

const
  DATA_ZOOM = 14; // deepest zoom of the elevation data
  GRID = 64;      // cells per tile side
  GV = GRID + 1;
  // floats per terrain vertex: pos3 nrm3 uv2 skirt1 depth1
  TV = 10;
  // the tile mask: MASK x MASK RGBA (see buildMask)
  MASK = 256;
  SHORE_MAX = 600;
  GC_WOOD = LC_WOOD;
  GC_ROCK = LC_ROCK;
  GC_PAVED = 8;

type
  // A decoded elevation tile: n x n samples (row by row, a Float32Array), metres.
  TElevTile = class
  public
    h: Variant;
    n: Integer;
    constructor Create(ah: Variant; an: Integer);
    // bilinear sample at a fractional position (0..1) inside the tile
    function sample(u, v: Float): Float;
  end;

  // (TileId) => ElevTile | nil (tiles at <= DATA_ZOOM)
  TElevFor = function(id: TTileId): TElevTile;
  // near(dx, dy): the raw samples of the neighbouring tile, or null
  TNearFn = function(dx, dy: Integer): Variant;
  // elevAt(u, v): raw height
  TElevAt = function(u, v: Float): Float;

// Terrarium RGBA -> metres: (R * 256 + G + B / 256) - 32768, as they are (a Float32Array).
function decodeRaw(rgba: Variant; n: Integer): Variant;
// Terrarium RGBA -> an ElevTile; given the tile's TileId, despiked and put on sea level.
function decodeTerrarium(rgba: Variant; n: Integer; id: TTileId = nil): TElevTile;
// the margin (samples) `despike` looks past a tile's edge, for spacing mPerPx
function spikePad(n: Integer; mPerPx: Float): Integer;
// The raw samples h (n x n) of tile id, despiked and put on sea level (see the JS).
function cleanElev(id: TTileId; h: Variant; n: Integer; near: TNearFn = nil; vt: Variant = nil): TElevTile;
// Fill in the ground under the buildings of a surface model; returns how many samples it lowered.
function unbuild(h: Variant; n: Integer; vt: Variant; mPerPx: Float): Integer;
// Take out bogus blocks and walls; returns how many samples it changed.
function despike(h: Variant; n: Integer; mPerPx: Float; seams: Boolean = false): Integer;
// Box-filtered mip chain of a square RGBA8 image (size a power of two): a JS array of Uint8Arrays.
function mipChain(data: Variant; size: Integer): Variant;
// runway: {a:[lat,lon], b:[lat,lon] (radians), ha, hb (m), hw (half width m), hl (extra length m)}
// Returns the levelled height (or the raw one) at a point.
function levelRunways(runways: Variant; lat, lon, raw: Float): Float;
// Squared distance (px) of every pixel of a w x h grid to the nearest `seed` pixel (a Float32Array).
function distanceField(seed: Variant; w, h: Integer): Variant;
// The tile mask from a VecTile of the data tile, for the sub-rectangle (ox, oy, sc) of it.
function buildMask(vt: Variant; ox, oy, sc, tileM: Float; elevAt: TElevAt = nil): Variant;
// common.wgsl `sea_state` (ocean.rs): how much of each wave cascade a stretch of water shows.
function seaState(wclass, sinlat, shore: Float): TVec;
// Bilinear lookup of channel ch in mip `level` of an RGBA mask chain, as the GPU samples it (0..1).
function maskAt(mips: Variant; level: Integer; u, v: Float; ch: Integer): Float;
// Build a terrain tile: {center, radius, verts: Float32Array, heights: Float32Array, water: Uint8Array, sea: Float32Array}
function buildTileMesh(id: TTileId; elevFor: TElevFor; runways: Variant = nil; maskMips: Variant = nil; patches: Variant = nil): Variant;
// Index buffer shared by every terrain tile (grid + four skirts): a Uint16Array.
function tileIndices: Variant;

implementation

const
  PAD = 32;
  EASE = 25;

function BIG: Float; begin result := 1e20; end;

{ TElevTile }

constructor TElevTile.Create(ah: Variant; an: Integer);
begin
  h := ah;
  n := an;
end;

function TElevTile.sample(u, v: Float): Float;
begin
  var nn := n;
  var x := Max(0, Min(u * nn - 0.5, nn - 1));
  var y := Max(0, Min(v * nn - 0.5, nn - 1));
  var x0 := Floor(x); var y0 := Floor(y);
  var x1 := Min(x0 + 1, nn - 1); var y1 := Min(y0 + 1, nn - 1);
  var fx := x - x0; var fy := y - y0;
  var hh := h;
  result := (JNum(hh[y0 * nn + x0]) * (1 - fx) + JNum(hh[y0 * nn + x1]) * fx) * (1 - fy) + (JNum(hh[y1 * nn + x0]) * (1 - fx) + JNum(hh[y1 * nn + x1]) * fx) * fy;
end;

function decodeRaw(rgba: Variant; n: Integer): Variant;
begin
  var h := F32(n * n);
  for var i := 0 to n * n - 1 do h[i] := JNum(rgba[i * 4]) * 256 + JNum(rgba[i * 4 + 1]) + JNum(rgba[i * 4 + 2]) / 256 - 32768;
  result := h;
end;

function decodeTerrarium(rgba: Variant; n: Integer; id: TTileId = nil): TElevTile;
begin
  var h := decodeRaw(rgba, n);
  if Assigned(id) then result := cleanElev(id, h, n) else result := TElevTile.Create(h, n);
end;

function spikePad(n: Integer; mPerPx: Float): Integer;
begin
  result := Min(Ceil(300 / mPerPx) + 1, n div 3);
end;

function cleanElev(id: TTileId; h: Variant; n: Integer; near: TNearFn = nil; vt: Variant = nil): TElevTile;
begin
  var mPerPx := id.widthM / n;
  var c := id.latLon(0.5, 0.5);
  var seams := ellipsoidal((c[0] * 180) / PI, (c[1] * 180) / PI);
  var pad := 0;
  if Assigned(near) then pad := spikePad(n, mPerPx);
  if pad > 0 then
  begin
    var w := n + 2 * pad;
    var big := F32(w * w);
    big.fill(NaN);
    for var dy := -1 to 1 do
      for var dx := -1 to 1 do
      begin
        var t: Variant;
        if (dx = 0) and (dy = 0) then t := h else t := near(dx, dy);
        if not Truthy(t) then continue;
        // the part of that tile inside the padded square
        var x0 := Max(0, pad + dx * n); var x1 := Min(w, pad + (dx + 1) * n);
        var y0 := Max(0, pad + dy * n); var y1 := Min(w, pad + (dy + 1) * n);
        for var y := y0 to y1 - 1 do
          for var x := x0 to x1 - 1 do big[y * w + x] := t[(y - pad - dy * n) * n + (x - pad - dx * n)];
      end;
    despike(big, w, mPerPx, seams);
    for var y := 0 to n - 1 do h.set(big.subarray((y + pad) * w + pad, (y + pad) * w + pad + n), y * n);
  end else despike(h, n, mPerPx, seams);
  if (not IsNullish(vt)) and (not IsNullish(vt.buildings)) and (ArrLen(vt.buildings) > 0) then unbuild(h, n, vt, mPerPx);
  fixEllipsoid(h, n, id);
  result := TElevTile.Create(h, n);
end;

function unbuild(h: Variant; n: Integer; vt: Variant; mPerPx: Float): Integer;
begin
  var m := U8(n * n);
  var ext := JNum(OrElse(vt.extent, 4096));
  var k := n / ext;
  for var bi := 0 to ArrLen(vt.buildings) - 1 do
  begin
    var r0 := vt.buildings[bi].rings[0];
    var rings := NewArr;
    if not IsUndef(r0) then
    begin
      var ring := NewArr;
      for var pi_ := 0 to ArrLen(r0) - 1 do ring.push(Arr([JNum(r0[pi_][0]) * k, JNum(r0[pi_][1]) * k]));
      rings.push(ring);
    end;
    fillRings(m, n, n, rings, 1);
  end;
  // (the hump is blurred out past the walls)
  var grow := Max(1, Round(MathRound(8 / mPerPx)));
  for var g := 0 to grow - 1 do
  begin
    var src := m.slice();
    for var y := 0 to n - 1 do
      for var x := 0 to n - 1 do
      begin
        if Truthy(src[y * n + x]) then continue;
        if ((x > 0) and Truthy(src[y * n + x - 1])) or ((x + 1 < n) and Truthy(src[y * n + x + 1])) or ((y > 0) and Truthy(src[(y - 1) * n + x])) or ((y + 1 < n) and Truthy(src[(y + 1) * n + x])) then m[y * n + x] := 1;
      end;
  end;
  // fill from the edge inwards, ring by ring
  var fill := F32(h);
  var front: TIntArray := [];
  for var i := 0 to n * n - 1 do if Truthy(m[i]) then front.Add(i);
  var lowered := 0;
  var pass := 0;
  while (front.Length > 0) and (pass < n) do
  begin
    var setI: TIntArray := [];
    var setV: TFloatArray := [];
    var rest: TIntArray := [];
    for var i in front do
    begin
      var x := i mod n; var y := (i - x) div n;
      var s: Float := 0; var c := 0;
      for var dy := -1 to 1 do
        for var dx := -1 to 1 do
        begin
          if (dx = 0) and (dy = 0) then continue;
          var xx := x + dx; var yy := y + dy;
          if (xx < 0) or (yy < 0) or (xx >= n) or (yy >= n) then continue;
          var j := yy * n + xx;
          if Truthy(m[j]) then continue;
          s := s + JNum(fill[j]);
          c := c + 1;
        end;
      if (c >= 2) or ((c > 0) and (pass > 2)) then
      begin
        setI.Add(i);
        setV.Add(s / c);
      end else rest.Add(i);
    end;
    if setI.Length = 0 then break;
    for var q := 0 to setI.Length - 1 do
    begin
      var i := setI[q]; var v := setV[q];
      fill[i] := v;
      m[i] := 0;
      if v < JNum(h[i]) then
      begin
        h[i] := v;
        lowered := lowered + 1;
      end;
    end;
    front := rest;
    pass := pass + 1;
  end;
  result := lowered;
end;

function RING: array of TVec;
begin
  result := [];
  for var k := 0 to 15 do result.Add([Cos((k * PI) / 8), Sin((k * PI) / 8)]);
end;

function orZero(x: Float): Float;
begin
  if IsNaNJS(x) or (x = 0) then result := 0 else result := x;
end;

function despikePass(h: Variant; n: Integer; mPerPx: Float; raw: Variant): Integer;
begin
  var src := h.slice();
  var radsR: TIntArray := [];
  var radsM: TFloatArray := [];
  var ms: TFloatArray := [60.0, 150.0, 300.0];
  for var m in ms do
  begin
    var r0 := Max(2, Round(MathRound(m / mPerPx)));
    if r0 < n / 3 then
    begin
      radsR.Add(r0);
      radsM.Add(r0 * mPerPx);
    end;
  end;
  if radsR.Length = 0 then exit(0);
  // (outside the tile: unknown, NaN; a block may run over the edge)
  var atv := function (x, y: Integer): Float
    begin
      if (x < 0) or (y < 0) or (x >= n) or (y >= n) then result := NaN else result := JNum(src[y * n + x]);
    end;
  var ringBuf := F32(16);
  // the lowest known of the four neighbours r away
  var low4 := function (x, y, r: Integer): Float
    begin
      var lo := Inf;
      var t1 := atv(x - r, y); var t2 := atv(x + r, y); var t3 := atv(x, y - r); var t4 := atv(x, y + r);
      if t1 < lo then lo := t1;
      if t2 < lo then lo := t2;
      if t3 < lo then lo := t3;
      if t4 < lo then lo := t4;
      result := lo;
    end;
  var rg := RING;
  var fixed := 0;
  for var y := 0 to n - 1 do
    for var x := 0 to n - 1 do
    begin
      var v := JNum(src[y * n + x]);
      // quick reject: not well above any of its four neighbours at either radius
      var any := false;
      for var r4 in radsR do if v - low4(x, y, r4) >= 40 then any := true;
      if not any then continue;
      var steep: Float := 1;
      if not IsNullish(raw) then
      begin
        var r0 := function (xx, yy: Integer): Float
          begin
            if (xx < 0) or (yy < 0) or (xx >= n) or (yy >= n) then result := NaN else result := JNum(raw[yy * n + xx]);
          end;
        var u := JNum(raw[y * n + x]);
        var d := Max(Max(orZero(u - r0(x - 1, y)), orZero(u - r0(x + 1, y))), Max(orZero(u - r0(x, y - 1)), orZero(u - r0(x, y + 1))));
        if d > 150 then steep := 0.6;
      end;
      var spike := false;
      var flo := Inf;
      for var ri := 0 to radsR.Length - 1 do
      begin
        var rr := radsR[ri]; var m := radsM[ri];
        // the third highest of the ring (of what lies in the tile)
        var k := 0;
        for var ci := 0 to 15 do
        begin
          var cx: Float := rg[ci][0]; var cy: Float := rg[ci][1];
          var fr: Float := rr;
          var t := atv(Round(MathRound(x + cx * fr)), Round(MathRound(y + cy * fr)));
          if t = t then
          begin
            ringBuf[k] := t;
            k := k + 1;
          end;
        end;
        if k < 7 then continue;
        var known := ringBuf.subarray(0, k).sort();
        var top := JNum(known[k - 3]);
        var f: Float := 3;
        if k >= 11 then f := 1.5 * steep;
        if v - top > Max(f * m, 40) then spike := true;
        // the lowest ring is the ground: a small ring may still lie on the block
        if top < flo then flo := top;
      end;
      if spike then
      begin
        h[y * n + x] := flo;
        fixed := fixed + 1;
      end;
    end;
  result := fixed;
end;

function despike(h: Variant; n: Integer; mPerPx: Float; seams: Boolean = false): Integer;
begin
  var fixed := 0;
  // (the sheer drops of the raw data: a peeled rim must not make new ones)
  var raw: Variant := JNull;
  if seams then raw := h.slice();
  var passes := 4;
  if seams then passes := 12;
  for var pass := 0 to passes - 1 do
  begin
    var k := despikePass(h, n, mPerPx, raw);
    fixed := fixed + k;
    if k = 0 then break;
  end;
  result := fixed;
end;

function mipChain(data: Variant; size: Integer): Variant;
begin
  var &out := Arr([data]);
  var s := size;
  var cur := data;
  while s > 1 do
  begin
    var h := s shr 1;
    var nxt := U8(h * h * 4);
    for var y := 0 to h - 1 do
      for var x := 0 to h - 1 do
        for var c := 0 to 3 do
        begin
          var a := (2 * y * s + 2 * x) * 4 + c;
          nxt[(y * h + x) * 4 + c] := (Integer(cur[a]) + Integer(cur[a + 4]) + Integer(cur[a + s * 4]) + Integer(cur[a + s * 4 + 4]) + 2) shr 2;
        end;
    &out.push(nxt);
    cur := nxt;
    s := h;
  end;
  result := &out;
end;

// ---------------------------------------------------------------- runways

function levelRunways(runways: Variant; lat, lon, raw: Float): Float;
begin
  var h := raw;
  for var i := 0 to ArrLen(runways) - 1 do
  begin
    var rw := runways[i];
    var a0 := JNum(rw.a[0]); var a1 := JNum(rw.a[1]);
    // local flat frame around the runway's start
    var cl := Cos(a0);
    var ex := (lon - a1) * cl * R; var ny := (lat - a0) * R;
    var bx := (JNum(rw.b[1]) - a1) * cl * R; var by := (JNum(rw.b[0]) - a0) * R;
    var len := Hypot2(bx, by);
    if len < 1 then continue;
    var dx := bx / len; var dy := by / len;
    var along := ex * dx + ny * dy;
    var across := Abs(-ex * dy + ny * dx);
    var hl := JNum(rw.hl); var hw := JNum(rw.hw);
    if (along < -hl - EASE) or (along > len + hl + EASE) or (across > hw + EASE) then continue;
    var t := Max(0, Min(1, along / len));
    var ha := JNum(rw.ha);
    var target := ha + (JNum(rw.hb) - ha) * t;
    var outA := Max(0, across - hw) / EASE;
    var outL := Max(Max(0, -hl - along), along - len - hl) / EASE;
    var w := 1 - Min(1, Max(outA, outL));
    w := w * w * (3 - 2 * w);
    h := h + (target - h) * w;
  end;
  result := h;
end;

// ---------------------------------------------------------------- tile mask

// 1D squared Euclidean distance transform (Felzenszwalb & Huttenlocher); BIG = no seed.
procedure edt1(f: Variant; n: Integer; d, v, z: Variant);
begin
  var k := 0;
  v[0] := 0;
  z[0] := -BIG;
  z[1] := BIG;
  for var q := 1 to n - 1 do
  begin
    var vk := Integer(v[k]);
    var s := (JNum(f[q]) + q * q - (JNum(f[vk]) + vk * vk)) / (2 * q - 2 * vk);
    while s <= JNum(z[k]) do
    begin
      k := k - 1;
      vk := Integer(v[k]);
      s := (JNum(f[q]) + q * q - (JNum(f[vk]) + vk * vk)) / (2 * q - 2 * vk);
    end;
    k := k + 1;
    v[k] := q;
    z[k] := s;
    z[k + 1] := BIG;
  end;
  k := 0;
  for var q := 0 to n - 1 do
  begin
    while JNum(z[k + 1]) < q do k := k + 1;
    var vk := Integer(v[k]);
    var dq := q - vk;
    d[q] := dq * dq + JNum(f[vk]);
  end;
end;

function distanceField(seed: Variant; w, h: Integer): Variant;
begin
  var &out := F32(w * h);
  var n := Max(w, h);
  var f := F64(n); var d := F64(n); var v := I32(n); var z := F64(n + 1);
  for var x := 0 to w - 1 do
  begin
    for var y := 0 to h - 1 do if Truthy(seed[y * w + x]) then f[y] := 0 else f[y] := BIG;
    edt1(f, h, d, v, z);
    for var y := 0 to h - 1 do &out[y * w + x] := d[y];
  end;
  for var y := 0 to h - 1 do
  begin
    for var x := 0 to w - 1 do f[x] := &out[y * w + x];
    edt1(f, w, d, v, z);
    for var x := 0 to w - 1 do &out[y * w + x] := d[x];
  end;
  result := &out;
end;

function ringsToPx(rings: Variant; ex, ey, k, add: Float): Variant;
begin
  result := NewArr;
  for var ri := 0 to ArrLen(rings) - 1 do
  begin
    var r := rings[ri];
    var o := NewArr;
    for var pi_ := 0 to ArrLen(r) - 1 do o.push(Arr([(JNum(r[pi_][0]) - ex) * k + add, (JNum(r[pi_][1]) - ey) * k + add]));
    result.push(o);
  end;
end;

function hasItems(v: Variant): Boolean;
begin
  result := (not IsNullish(v)) and (ArrLen(v) > 0);
end;

function buildMask(vt: Variant; ox, oy, sc, tileM: Float; elevAt: TElevAt = nil): Variant;
begin
  var P := MASK + 2 * PAD; // padded grid
  var SS := P * 2; // supersampled for the coverage
  var cls := U8(SS * SS);
  var hasVec := Truthy(vt) and (hasItems(vt.water) or hasItems(vt.landcover) or hasItems(vt.landuse) or hasItems(vt.roads) or hasItems(vt.buildings) or hasItems(vt.aeroPolys));
  if hasVec then
  begin
    var ext := JNum(vt.extent);
    var k := (MASK * 2) / sc / ext;
    var ex := ox * ext; var ey := oy * ext;
    // lakes and rivers on top of the ocean, so inland classes win where both exist
    var passes: TIntArray := [1, 2, 3];
    for var pass in passes do
      for var wi := 0 to ArrLen(vt.water) - 1 do
      begin
        var c := Integer(vt.water[wi][0]);
        if c <> pass then continue;
        var px := ringsToPx(vt.water[wi][1], ex, ey, k, PAD * 2);
        var lx := Inf; var ly := Inf; var hx := -Inf; var hy := -Inf;
        for var ri := 0 to ArrLen(px) - 1 do
          for var pj := 0 to ArrLen(px[ri]) - 1 do
          begin
            var p0 := JNum(px[ri][pj][0]); var p1 := JNum(px[ri][pj][1]);
            if p0 < lx then lx := p0;
            if p0 > hx then hx := p0;
            if p1 < ly then ly := p1;
            if p1 > hy then hy := p1;
          end;
        if (hx < 0) or (hy < 0) or (lx > SS) or (ly > SS) then continue;
        fillRings(cls, SS, SS, px, c, 'set');
      end;
  end else if Assigned(elevAt) then
  begin
    for var y := 0 to SS - 1 do
      for var x := 0 to SS - 1 do
      begin
        var u := Max(0, Min(1, ((x + 0.5) / 2 - PAD) / MASK)); var v := Max(0, Min(1, ((y + 0.5) / 2 - PAD) / MASK));
        if elevAt(u, v) < -1 then cls[y * SS + x] := 1;
      end;
  end;
  // coverage and class on the padded grid
  var cov := U8(P * P); var wcl := U8(P * P); var land := U8(P * P);
  for var y := 0 to P - 1 do
    for var x := 0 to P - 1 do
    begin
      var ca := Integer(cls[2 * y * SS + 2 * x]); var cb := Integer(cls[2 * y * SS + 2 * x + 1]);
      var cc := Integer(cls[(2 * y + 1) * SS + 2 * x]); var cd := Integer(cls[(2 * y + 1) * SS + 2 * x + 1]);
      var n := 0;
      if ca <> 0 then n := n + 1;
      if cb <> 0 then n := n + 1;
      if cc <> 0 then n := n + 1;
      if cd <> 0 then n := n + 1;
      var i := y * P + x;
      cov[i] := (n * 255) div 4;
      wcl[i] := Max(Max(ca, cb), Max(cc, cd)) * 80;
      if Integer(cov[i]) <= 127 then land[i] := 1 else land[i] := 0;
    end;
  if hasVec then
  begin
    // The margin past the edge of the vector tile has no water polygons: not land, just unknown.
    var ext := JNum(vt.extent);
    var k := MASK / sc / ext; // padded-grid pixels per vector unit
    var x0 := (0 - ox * ext) * k + PAD; var x1 := (ext - ox * ext) * k + PAD;
    var y0 := (0 - oy * ext) * k + PAD; var y1 := (ext - oy * ext) * k + PAD;
    for var y := 0 to P - 1 do
      for var x := 0 to P - 1 do
        if (x + 0.5 < x0) or (x + 0.5 > x1) or (y + 0.5 < y0) or (y + 0.5 > y1) then land[y * P + x] := 0;
  end;
  var d2 := distanceField(land, P, P);
  var pxM := tileM / MASK;
  var &out := U8(MASK * MASK * 4);
  for var y := 0 to MASK - 1 do
    for var x := 0 to MASK - 1 do
    begin
      var i := (y + PAD) * P + x + PAD; var o := (y * MASK + x) * 4;
      &out[o] := cov[i];
      &out[o + 1] := wcl[i];
      var dd := JNum(d2[i]);
      var dm: Float;
      if dd >= 1e19 then dm := SHORE_MAX else dm := Sqrt(dd) * pxM;
      if Truthy(land[i]) then &out[o + 3] := 0 else &out[o + 3] := MathRound(Sqrt(Min(dm / SHORE_MAX, 1)) * 255);
    end;
  if hasVec then
  begin
    // ground classes (B): wood and rock from the land cover, airfield pavement
    var ext := JNum(vt.extent);
    var k := MASK / sc / ext;
    var ex := ox * ext; var ey := oy * ext;
    var gb := U8(MASK * MASK);
    var wants: TIntArray := [GC_WOOD, GC_ROCK];
    var lc := OrElse(vt.landcover, NewArr);
    for var want in wants do
      for var li := 0 to ArrLen(lc) - 1 do
        if Integer(lc[li][0]) = want then fillRings(gb, MASK, MASK, ringsToPx(lc[li][1], ex, ey, k, 0), want, 'set');
    var ap := OrElse(vt.aeroPolys, NewArr);
    for var ai := 0 to ArrLen(ap) - 1 do
      if Integer(ap[ai][0]) <> AP_GROUNDS then fillRings(gb, MASK, MASK, ringsToPx(ap[ai][1], ex, ey, k, 0), GC_PAVED, 'set');
    var pxMk := tileM / MASK;
    var al := OrElse(vt.aeroLines, NewArr);
    for var li := 0 to ArrLen(al) - 1 do
    begin
      var l := al[li];
      var pts := NewArr;
      for var pi_ := 0 to ArrLen(l.pts) - 1 do pts.push(Arr([JNum(l.pts[pi_][0]) - ex, JNum(l.pts[pi_][1]) - ey]));
      thickLine(pts, k, (JNum(l.width) * 0.5 + 1) / pxMk, MASK, procedure (i: Integer) begin gb[i] := GC_PAVED; end);
    end;
    for var i := 0 to MASK * MASK - 1 do &out[i * 4 + 2] := gb[i];
  end;
  result := &out;
end;

function ssL(a, b, x: Float): Float;
begin
  var t := Max(0, Min(1, (x - a) / (b - a)));
  result := t * t * (3 - 2 * t);
end;

function seaState(wclass, sinlat, shore: Float): TVec;
begin
  if wclass > 2.5 then exit([0.0, 0.1, 0.45]);
  if wclass > 1.5 then exit([0.05, 0.45, 0.85]);
  var rough := 1 + 0.3 * ssL(0.55, 0.85, Abs(sinlat));
  result := [rough * (0.3 + 0.7 * shore), 0.75 + 0.25 * shore, 1];
end;

function maskAt(mips: Variant; level: Integer; u, v: Float; ch: Integer): Float;
begin
  var lv := Min(level, ArrLen(mips) - 1);
  var n := Max(MASK shr lv, 1);
  var m := mips[lv];
  var x := u * n - 0.5; var y := v * n - 0.5;
  var x0 := Floor(x); var y0 := Floor(y);
  var fx := x - x0; var fy := y - y0;
  var atf := function (i, j: Integer): Float
    begin
      result := JNum(m[(Max(0, Min(n - 1, j)) * n + Max(0, Min(n - 1, i))) * 4 + ch]) / 255;
    end;
  result := (atf(x0, y0) * (1 - fx) + atf(x0 + 1, y0) * fx) * (1 - fy) + (atf(x0, y0 + 1) * (1 - fx) + atf(x0 + 1, y0 + 1) * fx) * fy;
end;

function norm3(const v: TVec): TVec;
begin
  var l := Hypot3(v[0], v[1], v[2]);
  result := [v[0] / l, v[1] / l, v[2] / l];
end;

function buildTileMesh(id: TTileId; elevFor: TElevFor; runways: Variant = nil; maskMips: Variant = nil; patches: Variant = nil): Variant;
begin
  if IsNullish(runways) then runways := NewArr;
  if IsNullish(patches) then patches := NewArr;
  var anc := id.ancestor(DATA_ZOOM);
  var ox := anc.ox; var oy := anc.oy; var sc := anc.scale;
  // levelled airfields (airfield/level) that reach into this tile
  var pts0 := NewArr;
  if (ArrLen(patches) > 0) and (id.z >= 11) then
  begin
    var nw := id.latLon(0, 0); var se := id.latLon(1, 1);
    for var i := 0 to ArrLen(patches) - 1 do
      if patchTouches(patches[i], se[0], nw[0], nw[1], se[1]) then pts0.push(patches[i]);
  end;
  var elev := elevFor(anc.tile);
  var cll := id.latLon(0.5, 0.5);
  var center := llaToPos(cll[0], cll[1], 0);
  // grid with a one-cell border so normals are continuous across tiles
  var e := GV + 2;
  var pts := F64(e * e * 3);
  var hs := F32(e * e);
  var raws := F32(e * e);
  var wet := U8(e * e);
  var hasMask := not IsNullish(maskMips);
  for var j := 0 to e - 1 do
    for var i := 0 to e - 1 do
    begin
      var u := (i - 1) / GRID; var v := (j - 1) / GRID;
      var uc := Max(0, Min(1, u)); var vc := Max(0, Min(1, v));
      var ll := id.latLon(u, v);
      var raw: Float := 0;
      if Assigned(elev) then raw := elev.sample(ox + uc * sc, oy + vc * sc);
      var water: Boolean;
      var ocean := false;
      if hasMask then
      begin
        var mx := Min(Floor(uc * MASK), MASK - 1); var my := Min(Floor(vc * MASK), MASK - 1);
        var q := (my * MASK + mx) * 4;
        var m0 := maskMips[0];
        water := JNum(m0[q]) > 127;
        ocean := water and (JNum(m0[q + 1]) > 40) and (JNum(m0[q + 1]) < 120);
      end else water := raw < -1; // no vector mask: below sea level is water
      // the sea is at sea level: the elevation data has bogus peaks off some coasts
      var h: Float;
      if ocean then h := 0 else if water then h := Max(raw, 0) else h := raw;
      if (ArrLen(runways) > 0) and not water then h := levelRunways(runways, ll[0], ll[1], h);
      if (ArrLen(pts0) > 0) and not water then h := applyLevel(pts0, ll[0], ll[1], h);
      var p := llaToPos(ll[0], ll[1], h);
      var k := j * e + i;
      pts[k * 3] := p[0] - center[0];
      pts[k * 3 + 1] := p[1] - center[1];
      pts[k * 3 + 2] := p[2] - center[2];
      hs[k] := h;
      raws[k] := raw;
      if water then wet[k] := 1 else wet[k] := 0;
    end;
  var nskirt := 4 * GV;
  var verts := F32((GV * GV + nskirt) * TV);
  var heights := F32(GV * GV);
  var waterA := U8(GV * GV);
  var sea := F32(GV * GV);
  var radius: Float := 0;
  var PP := function (k: Integer): TVec
    begin
      result := [JNum(pts[k * 3]), JNum(pts[k * 3 + 1]), JNum(pts[k * 3 + 2])];
    end;
  var o := 0;
  for var j := 1 to GV do
    for var i := 1 to GV do
    begin
      var k := j * e + i;
      var p := PP(k);
      var up := norm3([p[0] + center[0], p[1] + center[1], p[2] + center[2]]);
      var a := PP(k + 1); var b := PP(k - 1); var c := PP(k - e); var d := PP(k + e);
      var t1: TVec := [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
      var t2: TVec := [c[0] - d[0], c[1] - d[1], c[2] - d[2]];
      var nv: TVec := [t1[1] * t2[2] - t1[2] * t2[1], t1[2] * t2[0] - t1[0] * t2[2], t1[0] * t2[1] - t1[1] * t2[0]];
      var nl := Hypot3(nv[0], nv[1], nv[2]);
      if (nl < 1e-9) or (nv[0] * up[0] + nv[1] * up[1] + nv[2] * up[2] <= 0) then nv := up
      else nv := [nv[0] / nl, nv[1] / nl, nv[2] / nl];
      radius := Max(radius, Hypot3(p[0], p[1], p[2]));
      heights[(j - 1) * GV + (i - 1)] := hs[k];
      waterA[(j - 1) * GV + (i - 1)] := wet[k];
      var isWet := Truthy(wet[k]);
      if isWet then
      begin
        // how much of the ocean's long waves this water shows (sources.rs `sea`)
        var u := (i - 1) / GRID; var v := (j - 1) / GRID;
        var wclv: Float := 1; var shore: Float := 1;
        if hasMask then
        begin
          wclv := (maskAt(maskMips, 1, u, v, 1) * 255) / 80;
          shore := Max(0, Min(1, (maskAt(maskMips, 3, u, v, 0) - 0.5) / 0.5));
          shore := shore * shore * (3 - 2 * shore);
        end;
        sea[(j - 1) * GV + (i - 1)] := seaState(wclv, Sin(id.latLon(u, v)[0]), shore)[0];
      end;
      verts[o] := p[0]; verts[o + 1] := p[1]; verts[o + 2] := p[2];
      verts[o + 3] := nv[0]; verts[o + 4] := nv[1]; verts[o + 5] := nv[2];
      verts[o + 6] := (i - 1) / GRID; verts[o + 7] := (j - 1) / GRID; verts[o + 8] := 0;
      if isWet then verts[o + 9] := Max(-JNum(raws[k]), 0) else verts[o + 9] := 0;
      o := o + TV;
    end;
  // skirts
  var drop := Max(id.widthM * 0.04, 4);
  var skirt := procedure (i, j: Integer)
    begin
      var s := (j * GV + i) * TV;
      var p: TVec := [JNum(verts[s]), JNum(verts[s + 1]), JNum(verts[s + 2])];
      var up := norm3([p[0] + center[0], p[1] + center[1], p[2] + center[2]]);
      verts.set(verts.subarray(s, s + TV), o);
      verts[o] := p[0] - up[0] * drop;
      verts[o + 1] := p[1] - up[1] * drop;
      verts[o + 2] := p[2] - up[2] * drop;
      verts[o + 8] := 1;
      o := o + TV;
    end;
  for var i := 0 to GV - 1 do skirt(i, 0);
  for var i := 0 to GV - 1 do skirt(i, GRID);
  for var j := 0 to GV - 1 do skirt(0, j);
  for var j := 0 to GV - 1 do skirt(GRID, j);
  result := NewObj;
  result.center := center;
  result.radius := radius + drop;
  result.verts := verts;
  result.heights := heights;
  result.water := waterA;
  result.sea := sea;
end;

function tileIndices: Variant;
begin
  var ix := NewArr;
  for var j := 0 to GRID - 1 do
    for var i := 0 to GRID - 1 do
    begin
      var a := j * GV + i; var b := a + 1; var c := (j + 1) * GV + i; var d := c + 1;
      ix.push(a, c, b, b, c, d);
    end;
  var base := GV * GV;
  for var ei := 0 to 3 do
  begin
    var s := base + ei * GV;
    var flip := (ei = 1) or (ei = 2);
    for var k := 0 to GRID - 1 do
    begin
      var a, b: Integer;
      case ei of
        0: begin a := k; b := k + 1; end;
        1: begin a := GRID * GV + k; b := GRID * GV + k + 1; end;
        2: begin a := k * GV; b := (k + 1) * GV; end;
      else
        begin a := k * GV + GRID; b := (k + 1) * GV + GRID; end;
      end;
      var c := s + k; var d := s + k + 1;
      if flip then ix.push(a, c, b, b, c, d)
      else ix.push(a, b, c, b, d, c);
    end;
  end;
  result := U16(ix);
end;

end.
