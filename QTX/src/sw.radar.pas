unit sw.radar;

// 1:1 port of NativeJS/src/radar.js
// Weather radar (port of radar.rs): where it is really raining and storming
// now, for live weather. RainViewer's free composite of the world's radar
// networks (no key, CORS) comes as Web Mercator tiles: a 3x3 block of zoom-6
// tiles round the aircraft (some 2 km a pixel) and the matching coverage
// tiles (where no radar sees). `analyse` turns the echoes into storm cells at
// the intense convective cores (bigger and more mature for bigger, stronger
// echoes), squall lines and supercells, and a place for the rain deck over the
// widespread lighter rain.
//
// The free tiles only come in one palette (Universal Blue, a colour per dBZ),
// so each pixel is read back to its reflectivity through RainViewer's table.
// Pure: radar_worker fetches and decodes the pictures. The analysis (cells,
// deck, the cover's data) is a JS object: it crosses from the worker.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

const
  // zoom of the radar tiles (the free API serves up to 7)
  Z = 6;

type
  // Reflectivity over a block of tiles: pixel (i, j) is global Web Mercator
  // pixel (gx0 + i, gy0 + j) at zoom z. dbz Float32Array (NaN = no echo),
  // cover Uint8Array (1 = some radar sees).
  TEcho = class
  public
    z, gx0, gy0, w, h: Integer;
    dbz, cover: Variant;
    constructor Create(az, agx0, agy0, aw, ah: Integer; adbz, acover: Variant);
    // the tiles round (lat, lon): [zoom, first tile x, first tile y, tiles across]; x wraps (mod 2^z)
    class function block(lat, lon: Float): TIntArray;
    // centre of pixel (i, j), degrees
    function deg(i, j: Float): TVec;
    // km a pixel spans on row j
    function kmPx(j: Float): Float;
    // (lat, lon) as pixel coordinates of this block (may fall outside it)
    function local(lat, lon: Float): TVec;
  end;

  // How much of the ground some radar sees, on a coarse grid.
  TCover = class
  public
    z, gx0, gy0, block, w, h: Integer;
    frac: Variant;
    constructor Create; overload;
    // from the analysis' plain object {z, gx0, gy0, block, w, h, frac}
    constructor Create(o: Variant); overload;
    // 0..1: none to full radar coverage at (lat, lon) degrees (0 outside the block)
    function &at(lat, lon: Float): Float;
    // the plain object (to post, to compare)
    function toObj: Variant;
  end;

// A radar tile's RGBA pixels (256x256) as reflectivity (dBZ; NaN = no echo): a Float32Array.
function decodeTile(rgba: Variant): Variant;
// A coverage tile: 1 where some radar sees (RainViewer paints the rest opaque black): a Uint8Array.
function decodeCover(rgba: Variant): Variant;
// degrees to global pixel coordinates at zoom z
function toPx(z: Integer; lat, lon: Float): TVec;
// great-circle distance, km
function distKm(const a, b: TVec): Float;
// the rain deck amount for a mean reflectivity: light rain a thin deck, heavy (40+ dBZ) the darkest
function deckAmount(dbz: Float): Float;
// The storm cells and the rain deck's place for the echoes round `at` [lat, lon]:
// {cells: [{lat, lon, rad km, age 0..1 (2 supercell), peak dBZ, len km, axis deg, parts}],
//  deck: {lat, lon, amount, frac} | null, cover: (plain TCover data), here: bool}
function analyse(e: TEcho; const at: TVec): Variant;

implementation

const
  RANGE_KM = 330;
  DECK_RANGE_KM = 200;
  RAIN_DBZ = 18;
  SHOWER_DBZ = 30;
  MAX_CELLS = 64;
  LINE_KM = 60;
  SUPER_DBZ = 57;
  SUPER_KM = 50;

function D2R: Float; begin result := PI / 180; end;

var
  gPalette, gExact: Variant;

// RainViewer's Universal Blue colours (RGBA) for each reflectivity (dBZ).
function PALETTE: Variant;
begin
  if not Truthy(gPalette) then
    asm
      @gPalette = [
        [-10, 0x63615914], [-9, 0x66635a19], [-8, 0x69665c1e], [-7, 0x6c685d24], [-6, 0x6f6b5f29], [-5, 0x726e612e], [-4, 0x75706234], [-3, 0x78736439],
        [-2, 0x7c75653e], [-1, 0x7f786744], [0, 0x827b6949], [1, 0x857d6a4e], [2, 0x88806c54], [3, 0x8b826d59], [4, 0x8e856f5e], [5, 0x92887164],
        [6, 0x9e93756e], [7, 0xaa9e7978], [8, 0xb6a97e82], [9, 0xc2b4828c], [10, 0xcec08796], [11, 0xd2c48ba0], [12, 0xd6c88faa], [13, 0xdacc93b4],
        [14, 0xded097be], [15, 0x88ddeeff], [16, 0x6cd1ebff], [17, 0x51c5e8ff], [18, 0x36bae5ff], [19, 0x1baee2ff], [20, 0x00a3e0ff], [21, 0x009ad5ff],
        [22, 0x0091caff], [23, 0x0088bfff], [24, 0x007fb4ff], [25, 0x0077aaff], [26, 0x0070a3ff], [27, 0x00699cff], [28, 0x006295ff], [29, 0x005b8eff],
        [30, 0x005588ff], [31, 0x005180ff], [32, 0x004e78ff], [33, 0x004a70ff], [34, 0x004768ff], [35, 0xffee00ff], [36, 0xffe000ff], [37, 0xffd200ff],
        [38, 0xffc500ff], [39, 0xffb700ff], [40, 0xffaa00ff], [41, 0xff9f00ff], [42, 0xff9500ff], [43, 0xff8b00ff], [44, 0xff8100ff], [45, 0xff4400ff],
        [46, 0xf23600ff], [47, 0xe62800ff], [48, 0xd91b00ff], [49, 0xcd0d00ff], [50, 0xc10000ff], [51, 0xa80000ff], [52, 0x8f0000ff], [53, 0x760000ff],
        [54, 0x5d0000ff], [55, 0xffaaffff], [56, 0xff9fffff], [57, 0xff95ffff], [58, 0xff8bffff], [59, 0xff81ffff], [60, 0xff77ffff], [61, 0xff6cffff],
        [62, 0xff62ffff], [63, 0xff58ffff], [64, 0xff4effff], [65, 0xffffffff], [75, 0x00ff00ff],
      ];
    end;
  result := gPalette;
end;

function EXACT: Variant;
begin
  if not Truthy(gExact) then
  begin
    gExact := NewMap;
    var p := PALETTE;
    for var i := 0 to ArrLen(p) - 1 do gExact.set(ToU32(p[i][1]), p[i][0]);
  end;
  result := gExact;
end;

function smoothstep(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

// the palette entry closest to a colour (should the tiles come smoothed, or alpha lose precision)
function nearest(r, g, b, a: Integer): Float;
begin
  var best := NaN; var bd := Inf;
  var p := PALETTE;
  for var i := 0 to ArrLen(p) - 1 do
  begin
    var c := Integer(p[i][1]);
    var d := Pow(r - Shr32(c, 24), 2) + Pow(g - (Shr32(c, 16) and 255), 2) + Pow(b - (Shr32(c, 8) and 255), 2) + Pow(a - (c and 255), 2);
    if d < bd then
    begin
      bd := d;
      best := JNum(p[i][0]);
    end;
  end;
  result := best;
end;

function decodeTile(rgba: Variant): Variant;
begin
  var &out := F32(256 * 256);
  var seen := NewMap;
  var ex := EXACT;
  for var k := 0 to 256 * 256 - 1 do
  begin
    var r := Integer(rgba[4 * k]); var g := Integer(rgba[4 * k + 1]); var b := Integer(rgba[4 * k + 2]); var a := Integer(rgba[4 * k + 3]);
    if a = 0 then
    begin
      &out[k] := NaN;
      continue;
    end;
    var c := ToU32((r shl 24) or (g shl 16) or (b shl 8) or a);
    var zz := seen.get(c);
    if IsUndef(zz) then
    begin
      zz := ex.get(c);
      if IsNullish(zz) then zz := nearest(r, g, b, a);
      seen.set(c, zz);
    end;
    &out[k] := zz;
  end;
  result := &out;
end;

function decodeCover(rgba: Variant): Variant;
begin
  var &out := U8(256 * 256);
  for var k := 0 to 256 * 256 - 1 do
    if JNum(rgba[4 * k + 3]) < 128 then &out[k] := 1 else &out[k] := 0;
  result := &out;
end;

function world(z: Integer): Float;
begin
  result := 256 * Pow(2, z);
end;

function toPx(z: Integer; lat, lon: Float): TVec;
begin
  result := [lonToMercX(lon * D2R) * world(z), latToMercY(lat * D2R) * world(z)];
end;

function toDeg(z: Integer; gx, gy: Float): TVec;
begin
  result := [mercYToLat(gy / world(z)) / D2R, (gx / world(z)) * 360 - 180];
end;

function distKm(const a, b: TVec): Float;
begin
  var la1 := a[0] * D2R; var la2 := b[0] * D2R;
  var h := Pow(Sin((la2 - la1) / 2), 2) + Cos(la1) * Cos(la2) * Pow(Sin(((b[1] - a[1]) * D2R) / 2), 2);
  result := 2 * 6371 * ArcSin(Min(Sqrt(h), 1));
end;

{ TEcho }

constructor TEcho.Create(az, agx0, agy0, aw, ah: Integer; adbz, acover: Variant);
begin
  z := az; gx0 := agx0; gy0 := agy0; w := aw; h := ah; dbz := adbz; cover := acover;
end;

// Z (inside TEcho the field z hides it)
function zoomZ: Integer; begin result := Z; end;

class function TEcho.block(lat, lon: Float): TIntArray;
begin
  var zz := zoomZ;
  var g := toPx(zz, lat, lon);
  var n := Round(Pow(2, zz));
  var tx := Floor(g[0] / 256); var ty := Floor(g[1] / 256);
  result := [zz, tx - 1, Min(Max(ty - 1, 0), n - 3), 3];
end;

function TEcho.deg(i, j: Float): TVec;
begin
  result := toDeg(z, gx0 + i + 0.5, gy0 + j + 0.5);
end;

function TEcho.kmPx(j: Float): Float;
begin
  result := (40075.017 * Cos(deg(0, j)[0] * D2R)) / world(z);
end;

function TEcho.local(lat, lon: Float): TVec;
begin
  var g := toPx(z, lat, lon);
  var wd := world(z);
  var x := g[0] - gx0;
  x := x - Floor(x / wd) * wd;
  result := [x - 0.5, g[1] - gy0 - 0.5];
end;

{ TCover }

constructor TCover.Create;
begin
  z := 0; gx0 := 0; gy0 := 0; block := 1; w := 0; h := 0; frac := NewArr;
end;

constructor TCover.Create(o: Variant);
begin
  if not Truthy(o) then
  begin
    Create;
    exit;
  end;
  z := Round(JNum(o.z)); gx0 := Round(JNum(o.gx0)); gy0 := Round(JNum(o.gy0)); block := Round(JNum(o.block));
  w := Round(JNum(o.w)); h := Round(JNum(o.h)); frac := o.frac;
end;

function TCover.toObj: Variant;
begin
  result := NewObj;
  result.z := z; result.gx0 := gx0; result.gy0 := gy0; result.block := block; result.w := w; result.h := h; result.frac := frac;
end;

function TCover.&at(lat, lon: Float): Float;
begin
  if ArrLen(frac) = 0 then exit(0);
  var g := toPx(z, lat, lon);
  var wp := world(z);
  var x := g[0] - gx0;
  x := x - Floor(x / wp) * wp;
  var b := block;
  x := x / b - 0.5;
  var y := (g[1] - gy0) / b - 0.5;
  if (x < -0.5) or (y < -0.5) or (x > w - 0.5) or (y > h - 0.5) then exit(0);
  x := Min(Max(x, 0), w - 1);
  y := Min(Max(y, 0), h - 1);
  var i := Min(Floor(x), Max(w - 2, 0)); var j := Min(Floor(y), Max(h - 2, 0));
  var fx := Min(Max(x - i, 0), 1); var fy := Min(Max(y - j, 0), 1);
  var fr := frac; var ww := w; var hh := h;
  var gf := function (a, c: Integer): Float
    begin
      result := JNum(fr[Min(c, hh - 1) * ww + Min(a, ww - 1)]);
    end;
  var top := gf(i, j) * (1 - fx) + gf(i + 1, j) * fx;
  var bot := gf(i, j + 1) * (1 - fx) + gf(i + 1, j + 1) * fx;
  result := top * (1 - fy) + bot * fy;
end;

// ---------------------------------------------------------------- analysis

type
  TSatFn = function(k: Integer): Float;

// summed-area table of a w x h grid (a Float64Array)
function sat(w, h: Integer; v: TSatFn): Variant;
begin
  var s := F64((w + 1) * (h + 1));
  for var j := 0 to h - 1 do
  begin
    var row: Float := 0;
    for var i := 0 to w - 1 do
    begin
      row := row + v(j * w + i);
      s[(j + 1) * (w + 1) + i + 1] := JNum(s[j * (w + 1) + i + 1]) + row;
    end;
  end;
  result := s;
end;

function boxSum(s: Variant; w, i0, j0, i1, j1: Integer): Float;
begin
  var w1 := w + 1;
  result := JNum(s[j1 * w1 + i1]) - JNum(s[j0 * w1 + i1]) - JNum(s[j1 * w1 + i0]) + JNum(s[j0 * w1 + i0]);
end;

function lin(dbz: Float): Float; begin result := Pow(10, dbz / 10); end;
function dbzOf(z: Float): Float; begin result := 10 * Log10F(Max(z, 1e-3)); end;

function deckAmount(dbz: Float): Float;
begin
  result := Min(Max(0.2 + ((dbz - 18) / 22) * 0.65, 0.15), 0.85);
end;

function cell(lat, lon, rad, age, peak, len, axis: Float; parts: Variant): Variant;
begin
  result := NewObj;
  result.lat := lat; result.lon := lon; result.rad := rad; result.age := age; result.peak := peak;
  result.len := len; result.axis := axis; result.parts := parts;
end;

// km east and north of `at` (flat: a few hundred km at most)
function kmOf(const at: TVec; c: Variant): TVec;
begin
  result := [(JNum(c.lon) - at[1]) * D2R * 6371 * Cos(at[0] * D2R), (JNum(c.lat) - at[0]) * D2R * 6371];
end;

// a large lone cell with a very intense core (hail) and no other strong echo near: a supercell (age 2)
function findSupercells(cells: Variant; const at: TVec): Variant;
begin
  var n := ArrLen(cells);
  var pos: TVecArray := [];
  for var i := 0 to n - 1 do pos.Add(kmOf(at, cells[i][1]));
  var big: array of Boolean := [];
  for var i := 0 to n - 1 do
  begin
    var c := cells[i][1];
    var b := (JNum(c.len) = 0) and (JNum(c.peak) >= SUPER_DBZ) and (JNum(c.rad) >= 8.5);
    if b then
      for var j := 0 to n - 1 do
      begin
        if j = i then continue;
        var o := cells[j][1];
        if not ((JNum(o.peak) < 40) or (Hypot2(pos[i][0] - pos[j][0], pos[i][1] - pos[j][1]) - JNum(o.len) * 0.5 > SUPER_KM)) then
        begin
          b := false;
          break;
        end;
      end;
    big.Add(b);
  end;
  for var i := 0 to n - 1 do if big[i] then cells[i][1].age := 2;
  result := cells;
end;

// strong cells (45 dBZ+) close together in a long, narrow row become one squall line
function findLines(cells: Variant; const at: TVec): Variant;
begin
  var n := ArrLen(cells);
  var strong: TIntArray := [];
  for var i := 0 to n - 1 do
  begin
    var c := cells[i][1];
    if (JNum(c.peak) >= 45) and (JNum(c.len) = 0) then strong.Add(i);
  end;
  var group: TIntArray := [];
  for var i := 0 to n - 1 do group.Add(i);
  var root := function (i: Integer): Integer
    begin
      while group[i] <> i do
      begin
        group[i] := group[group[i]];
        i := group[i];
      end;
      result := i;
    end;
  for var k := 0 to strong.Length - 1 do
    for var jj := k + 1 to strong.Length - 1 do
    begin
      var j := strong[jj];
      var i := strong[k];
      var a := kmOf(at, cells[i][1]); var b := kmOf(at, cells[j][1]);
      if Hypot2(a[0] - b[0], a[1] - b[1]) < 1.6 * (JNum(cells[i][1].rad) + JNum(cells[j][1].rad)) + 8 then group[root(i)] := root(j);
    end;
  var members := NewMap;
  for var i in strong do
  begin
    var r := root(i);
    if not Truthy(members.has(r)) then members.set(r, NewArr);
    members.get(r).push(i);
  end;
  var used: array of Boolean := [];
  for var i := 0 to n - 1 do used.Add(false);
  var lines := NewArr;
  var mv: Variant;
  asm @mv = [...(@members).values()]; end;
  for var mi := 0 to ArrLen(mv) - 1 do
  begin
    var m := mv[mi];
    var nm := ArrLen(m);
    if nm < 4 then continue;
    var p: TVecArray := [];
    for var qi := 0 to nm - 1 do p.Add(kmOf(at, cells[Integer(m[qi])][1]));
    var s0: Float := 0; var s1: Float := 0;
    for var q in p do s0 := s0 + q[0];
    for var q in p do s1 := s1 + q[1];
    var c: TVec := [s0 / p.Length, s1 / p.Length];
    var sxx: Float := 0; var syy: Float := 0; var sxy: Float := 0;
    for var q in p do
    begin
      var dx := q[0] - c[0]; var dy := q[1] - c[1];
      sxx := sxx + dx * dx;
      syy := syy + dy * dy;
      sxy := sxy + dx * dy;
    end;
    var th := 0.5 * ArcTan2(2 * sxy, sxx - syy);
    var ex := Cos(th); var ey := Sin(th);
    var along: TFloatArray := [];
    for var q in p do along.Add((q[0] - c[0]) * ex + (q[1] - c[1]) * ey);
    var sa: Float := 0;
    for var q in p do sa := sa + Pow((q[0] - c[0]) * -ey + (q[1] - c[1]) * ex, 2);
    var across := Sqrt(sa / p.Length);
    var lo := Inf; var hi := -Inf;
    for var av in along do
    begin
      lo := Min(lo, av);
      hi := Max(hi, av);
    end;
    var rs: Float := 0;
    for var qi := 0 to nm - 1 do rs := rs + JNum(cells[Integer(m[qi])][1].rad);
    var rad := rs / nm;
    var len := hi - lo;
    if (len + 2 * rad < LINE_KM) or (across > 0.2 * (len + 2 * rad)) then continue;
    var mid := 0.5 * (lo + hi);
    var x := c[0] + ex * mid; var y := c[1] + ey * mid;
    var lat := at[0] + y / 6371 / D2R;
    var lon := at[1] + x / RT(6371 * Cos(at[0] * D2R)) / D2R;
    var parts := NewArr;
    var age: Float := 0.9; var peak: Float := 0;
    for var qi := 0 to nm - 1 do
    begin
      var pc := cells[Integer(m[qi])][1];
      parts.push(pc);
      age := Max(age, JNum(pc.age));
      peak := Max(peak, JNum(pc.peak));
    end;
    for var qi := 0 to nm - 1 do used[Integer(m[qi])] := true;
    var axis := FMod(FMod(ArcTan2(ex, ey) / D2R, 180) + 180, 180);
    lines.push(Arr([Max(Hypot2(x, y), 0), cell(lat, lon, Min(Max(rad, 7), 11.5), age, peak, len, axis, parts)]));
  end;
  var &out := NewArr;
  for var i := 0 to n - 1 do if not used[i] then &out.push(cells[i]);
  for var i := 0 to ArrLen(lines) - 1 do &out.push(lines[i]);
  &out.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
  result := &out;
end;

function coarseCover(e: TEcho; b: Integer): TCover;
begin
  var bw := Ceil(e.w / b); var bh := Ceil(e.h / b);
  var frac := F32(bw * bh); var cnt := U32(bw * bh);
  for var j := 0 to e.h - 1 do
    for var i := 0 to e.w - 1 do
    begin
      var q := (j div b) * bw + (i div b);
      cnt[q] := JNum(cnt[q]) + 1;
      frac[q] := JNum(frac[q]) + JNum(e.cover[j * e.w + i]);
    end;
  for var q := 0 to bw * bh - 1 do frac[q] := JNum(frac[q]) / Max(JNum(cnt[q]), 1);
  result := TCover.Create;
  result.z := e.z; result.gx0 := e.gx0; result.gy0 := e.gy0; result.block := b; result.w := bw; result.h := bh;
  result.frac := JArrayCtor.from(frac);
end;

// the middle of an area of widespread rain, as near the aircraft (ax, ay pixels) as it is still rain
function findDeck(e: TEcho; ax, ay: Float): Variant;
begin
  var B := 4;
  var bw := Ceil(e.w / B); var bh := Ceil(e.h / B);
  // per block: covered pixels, raining pixels, their summed dBZ (capped at 45)
  var bc := U32(bw * bh); var br := U32(bw * bh); var bz := F64(bw * bh);
  for var j := 0 to e.h - 1 do
    for var i := 0 to e.w - 1 do
    begin
      var k := j * e.w + i; var q := (j div B) * bw + (i div B);
      if Truthy(e.cover[k]) then bc[q] := JNum(bc[q]) + 1;
      var zz := JNum(e.dbz[k]);
      if zz >= RAIN_DBZ then
      begin
        br[q] := JNum(br[q]) + 1;
        bz[q] := JNum(bz[q]) + Min(zz, 45);
      end;
    end;
  var best: Variant := JNull; var bs := -Inf;
  var rArea := 40;
  for var bj := 0 to bh - 1 do
    for var bi := 0 to bw - 1 do
    begin
      var x := bi * B + B / 2 - 0.5; var y := bj * B + B / 2 - 0.5;
      var kp := e.kmPx(y);
      var d := Hypot2(x - ax, y - ay) * kp;
      if d > DECK_RANGE_KM then continue;
      var rb := rArea / kp / B; var ri := Ceil(rb);
      var cov: Float := 0; var rain: Float := 0; var zs: Float := 0; var all: Float := 0;
      for var dj := -ri to ri do
        for var di := -ri to ri do
        begin
          var u := bi + di; var v := bj + dj;
          if (Hypot2(di, dj) > rb) or (u < 0) or (v < 0) or (u >= bw) or (v >= bh) then continue;
          var q := v * bw + u;
          all := all + B * B;
          cov := cov + JNum(bc[q]);
          rain := rain + JNum(br[q]);
          zs := zs + JNum(bz[q]);
        end;
      // half of it out of sight of any radar (or off the block): no judging it
      if (cov * 2 < all) or (rain = 0) then continue;
      var frac := rain / cov;
      if frac < 0.45 then continue;
      var score := (frac * 80) / (80 + d);
      if score > bs then
      begin
        bs := score;
        var ll := e.deg(x, y);
        best := NewObj;
        best.lat := ll[0]; best.lon := ll[1]; best.amount := deckAmount(zs / rain); best.frac := frac;
      end;
    end;
  result := best;
end;

function analyse(e: TEcho; const at: TVec): Variant;
begin
  var w := e.w; var h := e.h;
  var dbz := e.dbz;
  var echo := lambda (k: Integer): Boolean => not IsNaNJS(dbz[k]);
  var axy := e.local(at[0], at[1]);
  var ax := axy[0]; var ay := axy[1];
  var cover := coarseCover(e, 8);
  var here := cover.&at(at[0], at[1]) > 0.5;
  // convective or stratiform (Steiner, Houze & Yuter 1995): a core is strong
  // (40 dBZ) or stands well clear of the mean echo within 11 km
  var zsum := sat(w, h, function (k: Integer): Float begin if echo(k) then result := lin(JNum(dbz[k])) else result := 0; end);
  var nsum := sat(w, h, function (k: Integer): Float begin if echo(k) then result := 1 else result := 0; end);
  var conv := U8(w * h);
  for var j := 0 to h - 1 do
  begin
    var r := Round(Max(MathRound(11 / e.kmPx(j)), 1));
    var j0 := Max(j - r, 0); var j1 := Min(j + r + 1, h);
    for var i := 0 to w - 1 do
    begin
      var k := j * w + i;
      var zz := JNum(dbz[k]);
      if not (zz >= SHOWER_DBZ) then continue;
      var i0 := Max(i - r, 0); var i1 := Min(i + r + 1, w);
      var n := boxSum(nsum, w, i0, j0, i1, j1);
      var bg := Max(dbzOf(boxSum(zsum, w, i0, j0, i1, j1) / Max(n, 1)), 0);
      var dz: Float := 0;
      if bg < 42.43 then dz := 10 - (bg * bg) / 180;
      if (zz >= 40) or (zz - bg >= dz) then conv[k] := 1 else conv[k] := 0;
    end;
  end;
  // cells: the strongest cores first (3x3 mean); each takes its neighbourhood
  var csum := sat(w, h, function (k: Integer): Float begin if Truthy(conv[k]) then result := lin(JNum(dbz[k])) else result := 0; end);
  var cand := NewArr;
  for var k := 0 to w * h - 1 do
  begin
    if not Truthy(conv[k]) then continue;
    var i := k mod w; var j := k div w;
    var i0 := Max(i - 1, 0); var j0 := Max(j - 1, 0); var i1 := Min(i + 2, w); var j1 := Min(j + 2, h);
    cand.push(Arr([dbzOf(boxSum(csum, w, i0, j0, i1, j1) / Max(boxSum(nsum, w, i0, j0, i1, j1), 1)), k]));
  end;
  cand.sort(function (a, b: Variant): Float
    begin
      result := JNum(b[0]) - JNum(a[0]);
      if result = 0 then result := JNum(a[1]) - JNum(b[1]);
    end);
  var taken := U8(w * h);
  var cells := NewArr;
  for var ci := 0 to ArrLen(cand) - 1 do
  begin
    var peak := JNum(cand[ci][0]); var k := Integer(cand[ci][1]);
    if Truthy(taken[k]) or (peak < SHOWER_DBZ) then continue;
    var i := k mod w; var j := k div w;
    var kp := e.kmPx(j);
    if Hypot2(i - ax, j - ay) > RANGE_KM / kp then continue;
    // how much convective echo there is round it (within 20 km), and its centre of weight close in
    var rm := Ceil(20 / kp); var rc := Max(6 / kp, 1.5);
    var n := 0; var sw: Float := 0; var sx: Float := 0; var sy: Float := 0;
    for var dj := -rm to rm do
      for var di := -rm to rm do
      begin
        var d := Hypot2(di, dj); var x := i + di; var y := j + dj;
        if (d > rm) or (x < 0) or (y < 0) or (x >= w) or (y >= h) then continue;
        var q := y * w + x;
        if not Truthy(conv[q]) then continue;
        n := n + 1;
        if d <= rc then
        begin
          var wt := lin(JNum(dbz[q]));
          sw := sw + wt;
          sx := sx + wt * x;
          sy := sy + wt * y;
        end;
      end;
    var area := n * kp * kp;
    // a pixel or two: radar noise or a cumulus too small to bother with
    if area < 10 then
    begin
      taken[k] := 1;
      continue;
    end;
    var rEq := Sqrt(area / PI);
    var rad := Min(Max(1.7 + 0.38 * rEq + 3.5 * smoothstep(5, 16, rEq) + 1.8 * smoothstep(45, 58, peak), 2.2), 15);
    var age := Min(Max(0.1 + 0.9 * smoothstep(32, 52, peak), 0.9 * smoothstep(8, 13, rad)), 1);
    var cx, cy: Float;
    if sw > 0 then begin cx := sx / sw; cy := sy / sw; end else begin cx := i; cy := j; end;
    // its neighbourhood is its own: the next cell starts beyond it
    var rs := Max(1.7 * rad + 4, 10) / kp; var r := Ceil(rs);
    var rcx := Round(MathRound(cx)); var rcy := Round(MathRound(cy));
    for var dj := -r to r do
      for var di := -r to r do
      begin
        var x := rcx + di; var y := rcy + dj;
        if (Hypot2(di, dj) <= rs) and (x >= 0) and (y >= 0) and (x < w) and (y < h) then taken[y * w + x] := 1;
      end;
    taken[k] := 1;
    var ll := e.deg(cx, cy);
    cells.push(Arr([Hypot2(cx - ax, cy - ay) * kp, cell(ll[0], ll[1], rad, age, peak, 0, 0, NewArr)]));
  end;
  cells.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
  cells := cells.slice(0, MAX_CELLS);
  cells := findSupercells(findLines(cells, at), at);
  result := NewObj;
  var cl := NewArr;
  for var i := 0 to ArrLen(cells) - 1 do cl.push(cells[i][1]);
  result.cells := cl;
  result.deck := findDeck(e, ax, ay);
  result.cover := cover.toObj;
  result.here := here;
end;

end.
