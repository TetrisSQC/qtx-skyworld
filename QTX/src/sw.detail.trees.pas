unit sw.detail.trees;

// 1:1 port of NativeJS/src/detail/trees.js
// Trees (port of the tree half of src/trees.rs): procedurally grown models of
// ten kinds of tree, and their placement from land cover, land use, the
// satellite image (how green, dark and rough it is), climate by latitude and
// altitude, and a slow noise field so that species grow in stands.
//
// Browser simplification: two individuals per species instead of four, four
// levels of detail of the solid model (the Rust levels 0, 1, 3 and 4), no leaf
// cards, no impostors, no undergrowth. The renderer (sw.detail.layer) culls and picks
// a level per tree on the GPU and draws them instanced.
//
// The JS up vector Y is YUP (a local y would hide it).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.mvt, sw.detail.buildings;

const
  OAK = 0; MAPLE = 1; SPRUCE = 2; PINE = 3; PALM = 4; CYPRESS = 5; BIRCH = 6; TROPICAL = 7; BUSH = 8; GUM = 9;
  TREE_SPECIES = 10;
  VARIANTS = 2;
  NVAR = TREE_SPECIES * VARIANTS;
  // levels of detail: index -> the Rust model level it is made like
  LODS = 4;
  // most trees one tile may hold (one slot of the GPU instance pool)
  MAX_TREES = 32768;
  // floats (32-bit words) per tree mesh vertex: pos3, nrm snorm8x4, col unorm8x4, aux unorm8x4
  TVW = 6;

type
  // one tree model under construction (JS TB: v = [pos, nrm, col, leaf, ao, style], i)
  TTreeBuilder = class
  public
    vpos, vnrm, vcol: TVecArray;
    vleaf, vao, vsty: TFloatArray;
    ii: TIntArray;
    impostor: Boolean;
    constructor Create;
    function count: Integer;
    procedure sv(const pos, nrm, col: TVec; leaf, ao, style: Float);
    procedure blob(const c, r, crown, col: TVec; level: Integer; seed, lump: Float; const othersC, othersR: TVecArray; me: Integer);
    procedure tube(const pts: TVecArray; const radii: TFloatArray; sides: Integer; const col: TVec; style: Integer);
    // one skirt of a conifer: a jagged, drooping cone
    procedure skirt(y0, y1, r: Float; sides: Integer; const col: TVec; seed: Float);
    // a palm frond: an arching, folded strip
    procedure frond(const base: TVec; ang, ln, lift: Float; segs: Integer; const col: TVec; fold: Boolean);
  end;

  TTreeGrown = class
  public
    tb: TTreeBuilder;
    height, crownR: Float;
  end;

// distances (m) at which a tree changes to its next simpler model (shader `tr_lod`)
function LOD_DIST: TFloatArray;
// mean foliage colour (linear) per species; instances are tinted relative to it
function LEAF: array of TFloatArray;
function vnoise(px, py, pz: Float): Float;
// icosphere: level 0 = 20 faces, level 1 = 80; [verts, faces] as a JS pair
function ico(level: Integer): Variant;
// Grow one individual of a species at one of the LODS levels.
function grow(species, variant, level: Integer): TTreeGrown;
// Every tree model, packed for the GPU: {verts (Uint32Array, TVW words per vertex), idx (Uint32Array),
// meshes [{first, count, base}] at v * LODS + level, dims [{height, crownR}], full} (a JS object)
function buildTreeMeshes: Variant;
// How likely each species is at a place: climate, regional specialities, city / scrub / wild.
function speciesWeights(lat, lon, elev: Float; urban, arid, scrub: Boolean): TFloatArray;
// RASTER^2 mask of where nothing grows: roads, water, pitches, airfields.
function blockMask(cx: TCtx; vt: Variant): Variant;
// Pack a tree instance's attributes into 32 bits (see the shader's tr_unpack).
function packTree(variant: Integer; scale, yaw: Float; const tint: TFloatArray): Float;
// {variant, scale, yaw, tint}
function unpackTree(k: Float): Variant;
// Decide where trees stand in a tile and what they are: {inst: Float32Array, n}
function placeTrees(cx: TCtx; vt: Variant; hoods: THoods; built: Variant; density: Float = 1): Variant;

implementation

function LOD_DIST: TFloatArray; begin result := [170.0, 480.0, 1250.0]; end;
function RUST_LOD: TIntArray; begin result := [0, 1, 3, 4]; end;
function YUP: TVec; begin result := [0.0, 1.0, 0.0]; end;

function clamp(x, a, b: Float): Float;
begin
  result := Max(a, Min(b, x));
end;

var LEAFC: array of TFloatArray;
function LEAF: array of TFloatArray;
begin
  if LEAFC.Length = 0 then
    asm @LEAFC = [[0.075, 0.135, 0.04], [0.09, 0.165, 0.045], [0.032, 0.08, 0.048], [0.05, 0.1, 0.042], [0.085, 0.15, 0.04],
      [0.036, 0.078, 0.04], [0.13, 0.2, 0.05], [0.06, 0.14, 0.035], [0.09, 0.12, 0.05], [0.085, 0.12, 0.075]]; end;
  result := LEAFC;
end;

// ---------------------------------------------------------------- random, noise
type
  TTreeRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function r(a, b: Float): Float;
    function disc: TVec;
  end;

constructor TTreeRng.Create(seed: Integer);
begin
  var v: Integer;
  asm @v = (@seed) >>> 0; end;
  s := v;
end;

function TTreeRng.f: Float;
begin
  var v := s;
  asm
    let s = (Math.imul(@v, 747796405) + 2891336453) >>> 0;
    @v = s;
    const w = Math.imul(((s >>> ((s >>> 28) + 4)) ^ s) >>> 0, 277803737) >>> 0;
    @result = (((w >>> 22) ^ w) >>> 0) / 4294967295;
  end;
  s := v;
end;

function TTreeRng.r(a, b: Float): Float;
begin
  result := a + (b - a) * f;
end;

function TTreeRng.disc: TVec;
begin
  var a := f * TAU; var rr := Sqrt(f);
  result := [Cos(a) * rr, Sin(a) * rr];
end;

function vnoiseH(ix, iy, iz, x, y, z: Integer): Float;
begin
  var a, b: Integer;
  asm
    @a = Math.imul(((@ix) + (@x)) | 0, 73856093) ^ Math.imul(((@iy) + (@y)) | 0, 19349663);
    @b = Math.imul(((@iz) + (@z)) | 0, 83492791);
  end;
  result := hash(a, b);
end;

function lerp(a, b, t: Float): Float; begin result := a + (b - a) * t; end;

function vnoise(px, py, pz: Float): Float;
begin
  var ix := MathFloor(px); var iy := MathFloor(py); var iz := MathFloor(pz);
  var fx := px - ix; var fy := py - iy; var fz := pz - iz;
  fx := fx * fx * (3 - 2 * fx);
  fy := fy * fy * (3 - 2 * fy);
  fz := fz * fz * (3 - 2 * fz);
  var jx := Round(ix); var jy := Round(iy); var jz := Round(iz);
  result := lerp(lerp(lerp(vnoiseH(jx, jy, jz, 0, 0, 0), vnoiseH(jx, jy, jz, 1, 0, 0), fx), lerp(vnoiseH(jx, jy, jz, 0, 1, 0), vnoiseH(jx, jy, jz, 1, 1, 0), fx), fy),
    lerp(lerp(vnoiseH(jx, jy, jz, 0, 0, 1), vnoiseH(jx, jy, jz, 1, 0, 1), fx), lerp(vnoiseH(jx, jy, jz, 0, 1, 1), vnoiseH(jx, jy, jz, 1, 1, 1), fx), fy), fz);
end;

// ---------------------------------------------------------------- vec3
function add3(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1], a[2] + b[2]]; end;
function sub3(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; end;
function mul3(const a: TVec; s: Float): TVec; begin result := [a[0] * s, a[1] * s, a[2] * s]; end;
function mulv(const a, b: TVec): TVec; begin result := [a[0] * b[0], a[1] * b[1], a[2] * b[2]]; end;
function divv(const a, b: TVec): TVec; begin result := [a[0] / b[0], a[1] / b[1], a[2] / b[2]]; end;
function len3(const a: TVec): Float; begin result := Hypot3(a[0], a[1], a[2]); end;
function cross3(const a, b: TVec): TVec; begin result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; end;
function norm3(const a: TVec): TVec;
begin
  var l := len3(a);
  if l > 0 then result := mul3(a, 1 / l) else result := [0.0, 0.0, 0.0];
end;

function octa: Variant;
begin
  asm @result = [[[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]], [[2, 4, 0], [2, 0, 5], [2, 5, 1], [2, 1, 4], [3, 0, 4], [3, 5, 0], [3, 1, 5], [3, 4, 1]]]; end;
end;

var icoCache: Variant;
function ico(level: Integer): Variant;
var
  v: TVecArray;
  cache: Variant;

  function mid(a, b: Integer): Integer;
  begin
    var k := Min(a, b) * 100000 + Max(a, b);
    if not Truthy(cache.has(k)) then
    begin
      v.Add(norm3(mul3(add3(v[a], v[b]), 0.5)));
      cache.set(k, v.Length - 1);
    end;
    result := cache.get(k);
  end;

begin
  if not Truthy(icoCache) then asm @icoCache = new Map(); end;
  if Truthy(icoCache.has(level)) then exit(icoCache.get(level));
  var t := (1 + Sqrt(RT(5))) / 2;
  v := [];
  for var p in [V3(-1, t, 0), V3(1, t, 0), V3(-1, -t, 0), V3(1, -t, 0), V3(0, -1, t), V3(0, 1, t), V3(0, -1, -t), V3(0, 1, -t), V3(t, 0, -1), V3(t, 0, 1), V3(-t, 0, -1), V3(-t, 0, 1)] do v.Add(norm3(p));
  var f: array of TIntArray;
  asm @f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]; end;
  for var l := 0 to level - 1 do
  begin
    asm @cache = new Map(); end;
    var nf: array of TIntArray := [];
    for var tr in f do
    begin
      var a := mid(tr[0], tr[1]); var b := mid(tr[1], tr[2]); var c := mid(tr[2], tr[0]);
      nf.Add([tr[0], a, c]);
      nf.Add([tr[1], b, a]);
      nf.Add([tr[2], c, b]);
      nf.Add([a, b, c]);
    end;
    f := nf;
  end;
  asm @result = [@v, @f]; end;
  icoCache.set(level, result);
end;

// [p, n] of a lumpy blob vertex
function lumpy(const d: TVec; seed, lump: Float; var n: Float): TVec;
begin
  n := vnoise(d[0] * 1.9 + seed * 17, d[1] * 1.9 + seed * 17, d[2] * 1.9 + seed * 17);
  var k := vnoise(d[0] * 5.3 + seed * 5 + 3.7, d[1] * 5.3 + seed * 5 + 3.7, d[2] * 5.3 + seed * 5 + 3.7);
  var p := mul3(d, 1 + (n - 0.5) * 2 * lump + (k - 0.5) * 0.9 * lump);
  if p[1] < 0 then p[1] := p[1] * 0.6;
  result := p;
end;

function buried(const p: TVec; const bc, br: TVecArray; skip: Integer): Float;
begin
  var m: Float := 0;
  for var k := 0 to bc.Length - 1 do
    if k <> skip then m := Max(m, 1 - len3(divv(sub3(p, bc[k]), br[k])));
  result := m;
end;

// ---------------------------------------------------------------- tree builder
constructor TTreeBuilder.Create;
begin
  vpos := []; vnrm := []; vcol := [];
  vleaf := []; vao := []; vsty := [];
  ii := [];
  impostor := false;
end;

function TTreeBuilder.count: Integer;
begin
  result := vpos.Length;
end;

procedure TTreeBuilder.sv(const pos, nrm, col: TVec; leaf, ao, style: Float);
begin
  vpos.Add(pos);
  vnrm.Add(nrm);
  vcol.Add(col);
  vleaf.Add(leaf);
  vao.Add(ao);
  vsty.Add(style);
end;

procedure TTreeBuilder.blob(const c, r, crown, col: TVec; level: Integer; seed, lump: Float; const othersC, othersR: TVecArray; me: Integer);
begin
  var vf: Variant;
  if level < 0 then vf := octa else vf := ico(level);
  var vs: TVecArray; var fs: array of TIntArray;
  asm @vs = (@vf)[0]; @fs = (@vf)[1]; end;
  var b := count;
  for var d in vs do
  begin
    var n: Float;
    var p := lumpy(d, seed, lump, n);
    var pos := add3(c, mulv(p, r));
    var nrm := norm3(add3(mul3(d, 0.45), mul3(norm3(sub3(pos, crown)), 0.55)));
    var shade := (0.62 + 0.42 * (d[1] * 0.5 + 0.5)) * (0.86 + 0.28 * n);
    var ao := 1 - 0.65 * clamp(buried(pos, othersC, othersR, me) / 0.4, 0, 1);
    sv(pos, nrm, mul3(col, shade), 1, ao, 0);
  end;
  for var f in fs do
  begin
    ii.Add(b + f[0]);
    ii.Add(b + f[1]);
    ii.Add(b + f[2]);
  end;
end;

procedure TTreeBuilder.tube(const pts: TVecArray; const radii: TFloatArray; sides: Integer; const col: TVec; style: Integer);
begin
  var b := count;
  for var k := 0 to pts.Length - 1 do
  begin
    var p := pts[k];
    var dir := norm3(sub3(pts[Min(k + 1, pts.Length - 1)], pts[Max(k - 1, 0)]));
    var x := norm3(cross3(dir, [0.3, 0.1, 0.9]));
    var y := cross3(dir, x);
    for var s := 0 to sides - 1 do
    begin
      var a := (s / sides) * TAU;
      var n := add3(mul3(x, Cos(a)), mul3(y, Sin(a)));
      var sh := 0.8 + 0.4 * hash(k * 7 + s, 3);
      sv(add3(p, mul3(n, radii[k])), n, mul3(col, sh), 0, 1, style);
    end;
  end;
  for var k := 0 to pts.Length - 2 do
    for var s := 0 to sides - 1 do
    begin
      var a := b + k * sides + s; var c := b + k * sides + ((s + 1) mod sides);
      ii.Add(a); ii.Add(c); ii.Add(a + sides);
      ii.Add(c); ii.Add(c + sides); ii.Add(a + sides);
    end;
end;

function floorU(x: Float): Integer;
begin
  asm @result = Math.floor(@x) >>> 0; end;
end;

procedure TTreeBuilder.skirt(y0, y1, r: Float; sides: Integer; const col: TVec; seed: Float);
begin
  var b := count;
  sv(mul3(YUP, y1), YUP, mul3(col, 1.15), 1, 0.8, 0);
  for var s := 0 to sides - 1 do
  begin
    var a := ((s + seed) / sides) * TAU;
    var jg: Float := 0.72;
    if s mod 2 = 0 then jg := 1;
    var jag := jg * (0.85 + 0.3 * hash(s, floorU(seed * 977)));
    var d: TVec := [Cos(a), 0, Sin(a)];
    var sh := 0.6 + 0.3 * hash(s + 3, floorU(seed * 577));
    sv(add3(mul3(d, r * jag), mul3(YUP, y0 - (jag - 0.7) * (y1 - y0) * 0.25)), norm3(add3(d, mul3(YUP, 0.55))), mul3(col, sh), 1, 1, 0);
  end;
  for var s := 0 to sides - 1 do
  begin
    ii.Add(b);
    ii.Add(b + 1 + s);
    ii.Add(b + 1 + ((s + 1) mod sides));
  end;
end;

procedure TTreeBuilder.frond(const base: TVec; ang, ln, lift: Float; segs: Integer; const col: TVec; fold: Boolean);
begin
  var d: TVec := [Cos(ang), 0, Sin(ang)];
  var side: TVec := [-Sin(ang), 0, Cos(ang)];
  var b := count;
  var per := 2;
  if fold then per := 3;
  for var k := 0 to segs do
  begin
    var t := k / segs;
    var spine := add3(add3(base, mul3(d, ln * t)), mul3(YUP, ln * (lift * t - 0.95 * t * t)));
    var w := ln * 0.17 * Sin(PI * (t * 0.86 + 0.1));
    var c := mul3(col, 0.75 + 0.4 * t);
    var n := norm3(add3(YUP, mul3(d, 1.9 * t - lift)));
    var l := sub3(add3(spine, mul3(side, w)), mul3(YUP, w * 0.45)); var r := sub3(sub3(spine, mul3(side, w)), mul3(YUP, w * 0.45));
    sv(l, norm3(add3(n, mul3(side, 0.4))), c, 1, 1, 0);
    if fold then sv(spine, n, c, 1, 1, 0);
    sv(r, norm3(sub3(n, mul3(side, 0.4))), c, 1, 1, 0);
  end;
  for var k := 0 to segs - 1 do
    for var j := 0 to per - 2 do
    begin
      var a := b + k * per + j;
      ii.Add(a); ii.Add(a + 1); ii.Add(a + per);
      ii.Add(a + 1); ii.Add(a + per + 1); ii.Add(a + per);
    end;
end;

// ---------------------------------------------------------------- grow
function grow(species, variant, level: Integer): TTreeGrown;
begin
  var lod := RUST_LOD[level];
  var rng := TTreeRng.Create(species * 131 + variant * 17 + 7);
  var t := TTreeBuilder.Create;
  var l0 := LEAF[species];
  var m0 := rng.r(0.85, 1.15); var m1 := rng.r(0.9, 1.1); var m2 := rng.r(0.8, 1.2);
  var leaf := mulv([l0[0], l0[1], l0[2]], [m0, m1, m2]);
  var bc: TVec;
  if species = BIRCH then bc := [0.48, 0.47, 0.43]
  else if species = GUM then bc := [0.4, 0.36, 0.3]
  else if species = PINE then bc := [0.13, 0.085, 0.06]
  else if species = PALM then bc := [0.2, 0.17, 0.13]
  else bc := [0.085, 0.065, 0.045];
  var bark := mul3(bc, rng.r(0.8, 1.2));
  var barkStyle := 0;
  if species = BIRCH then barkStyle := 1 else if species = GUM then barkStyle := 3;
  var sidesT: TIntArray := [7, 5, 4, 3, 3];
  var ilevelT: TIntArray := [1, 0, 0, 0, -1];
  var sides := sidesT[lod]; var ilevel := ilevelT[lod];
  var hasTrunk := lod < 4;
  var la := rng.r(-1, 1); var lc := rng.r(-1, 1);
  var lean: TVec := [la, 0, lc];
  var dh: Float := 10; var dr: Float := 3;
  var blobC: TVecArray := []; var blobR: TVecArray := [];
  if species = SPRUCE then
  begin
    var h := rng.r(15, 20); var r := rng.r(2.4, 3.3);
    var nT: TIntArray := [5, 4, 3, 1, 1];
    var n := nT[lod];
    var base := rng.r(1.2, 2.6);
    if hasTrunk then t.tube([mul3(YUP, -0.3), mul3(YUP, 0.5), mul3(YUP, h * 0.8)], [0.42, 0.28, 0.06], sides, bark, 0);
    var skT: TIntArray := [9, 8, 7, 5, 4];
    for var k := 0 to n - 1 do
    begin
      var f := k / n;
      var y0 := base + (h - base) * f; var y1 := base + (h - base) * Min(f + 1.6 / n, 1);
      t.skirt(y0, y1 + 0.3, r * (1 - f * 0.82), skT[lod], mul3(leaf, 1 - 0.12 * f), variant * 0.37 + k * 0.21);
    end;
    dh := h; dr := r;
  end
  else if species = PALM then
  begin
    var h := rng.r(8, 13);
    var bend := mul3(lean, rng.r(0.3, 1.4));
    var top := add3(mul3(YUP, h), bend);
    var trP: TVecArray := []; var trR: TFloatArray := [];
    for var k := 0 to 4 do
    begin
      var f := k / 4;
      trP.Add(add3(mul3(YUP, h * f), mul3(bend, f * f)));
      var extra: Float := 0;
      if k = 0 then extra := 0.1;
      trR.Add(0.24 - 0.09 * f + extra);
    end;
    if lod = 0 then t.tube(trP, trR, sides, bark, 2)
    else t.tube([trP[0], trP[2], trP[4]], [trR[0], trR[2], trR[4]], sides, bark, 2);
    var nT: TIntArray := [11, 9, 7, 5, 4];
    var sgT: TIntArray := [5, 3, 2, 1, 1];
    var n := nT[lod];
    for var k := 0 to n - 1 do
    begin
      var a := (k / n) * TAU + rng.r(-0.25, 0.25);
      var lift: Float;
      if k mod 3 = 0 then lift := rng.r(0.75, 1) else lift := rng.r(0.3, 0.7);
      var ln := rng.r(3.2, 4.4);
      t.frond(top, a, ln, lift, sgT[lod], leaf, lod = 0);
      rng.f;
    end;
    dh := h + 1.5; dr := 3.6;
  end
  else if species = CYPRESS then
  begin
    var h := rng.r(10, 16); var r := rng.r(1, 1.6);
    var rgT: TIntArray := [6, 5, 4, 3, 2]; var sdT: TIntArray := [8, 6, 5, 4, 3];
    var rings := rgT[lod]; var sd := sdT[lod];
    var b := t.count;
    var seed := rng.f;
    for var k := 0 to rings do
    begin
      var f := k / rings;
      var prof := Pow(Min(f * 3, 1), 0.6) * Pow(1 - f, 0.75) * 1.75;
      for var s := 0 to sd - 1 do
      begin
        var a := (s / sd) * TAU + f * 1.3;
        var d: TVec := [Cos(a), 0, Sin(a)];
        var rr := r * prof * (0.85 + 0.3 * vnoise(d[0] * 2 + seed * 9, f * 5 + seed * 9, d[2] * 2 + seed * 9));
        t.sv(add3(mul3(d, rr), mul3(YUP, 0.5 + (h - 0.5) * f)), norm3(add3(d, mul3(YUP, 0.3))), mul3(leaf, 0.6 + 0.5 * f), 1, 1, 0);
      end;
    end;
    for var k := 0 to rings - 1 do
      for var s := 0 to sd - 1 do
      begin
        var a := b + k * sd + s; var c := b + k * sd + ((s + 1) mod sd);
        t.ii.Add(a); t.ii.Add(c); t.ii.Add(a + sd);
        t.ii.Add(c); t.ii.Add(c + sd); t.ii.Add(a + sd);
      end;
    if hasTrunk then t.tube([mul3(YUP, -0.3), mul3(YUP, 1)], [0.26, 0.16], sides, bark, 0);
    dh := h; dr := r;
  end
  else
  begin
    // broadleaf-style trees: a trunk, a few limbs and masses of foliage
    var h, th, tr, sx, sy, bx, by, lump: Float; var n: Integer;
    case species of
      OAK: begin h := rng.r(10, 14); th := rng.r(2.8, 4.2); tr := 0.4; sx := 3.0; sy := 1.6; bx := 2.9; by := 2.2; n := 6; lump := 0.24; end;
      MAPLE: begin h := rng.r(13, 18); th := rng.r(3.5, 5.5); tr := 0.34; sx := 2.0; sy := 3.0; bx := 2.7; by := 2.6; n := 5; lump := 0.22; end;
      PINE: begin h := rng.r(14, 19); th := rng.r(8, 11); tr := 0.3; sx := 2.4; sy := 1.1; bx := 2.5; by := 1.3; n := 4; lump := 0.3; end;
      BIRCH: begin h := rng.r(11, 16); th := rng.r(3.5, 5); tr := 0.16; sx := 1.0; sy := 3.2; bx := 1.7; by := 2.0; n := 4; lump := 0.3; end;
      TROPICAL: begin h := rng.r(9, 13); th := rng.r(4, 6); tr := 0.36; sx := 4.2; sy := 0.6; bx := 3.6; by := 1.25; n := 5; lump := 0.22; end;
      BUSH: begin h := rng.r(1.6, 2.8); th := 0; tr := 0; sx := 0.9; sy := 0.2; bx := 1.2; by := 1.0; n := 3; lump := 0.3; end;
    else
      begin h := rng.r(17, 24); th := rng.r(7, 10); tr := 0.36; sx := 2.8; sy := 4.0; bx := 2.1; by := 1.7; n := 6; lump := 0.34; end;
    end;
    var isLow := species = BUSH;
    var cy: Float;
    if isLow then cy := 0.8 else cy := th + (h - th) * 0.5;
    var crown: TVec := [lean[0] * 0.6, cy, lean[2] * 0.6];
    for var k := 0 to n - 1 do
    begin
      var d := rng.disc;
      var fy: Float := 0;
      if n > 1 then fy := (k / (n - 1)) * 2 - 1;
      var ry := rng.r(0.7, 1);
      var c := add3(crown, [d[0] * sx, fy * sy * ry, d[1] * sx]);
      var s := rng.r(0.8, 1.15);
      var rz := rng.r(0.85, 1.15);
      blobC.Add(c);
      blobR.Add([bx * s, by * s * rz, bx * s]);
    end;
    if not isLow then
    begin
      var top: TVec := [crown[0] * 0.7, th + (cy - th) * 0.6, crown[2] * 0.7];
      var trunkP: TVecArray := [mul3(YUP, -0.3), mul3(YUP, 0.25), mul3(YUP, 0.9), V3(top[0] * 0.4, th * 0.75, top[2] * 0.4), top];
      var trunkR: TFloatArray := [tr * 1.7, tr * 1.25, tr, tr * 0.8, tr * 0.45];
      if lod = 0 then
      begin
        t.tube(trunkP, trunkR, sides, bark, barkStyle);
        for var c in blobC do
        begin
          var fr := add3(trunkP[3], mul3(sub3(trunkP[4], trunkP[3]), rng.r(0, 0.8)));
          t.tube([fr, add3(mul3(add3(fr, c), 0.5), mul3(YUP, 0.4)), c], [tr * 0.42, tr * 0.3, tr * 0.12], 5, bark, barkStyle);
        end;
      end
      else if lod = 1 then t.tube([trunkP[0], trunkP[2], trunkP[3], trunkP[4]], [trunkR[0], trunkR[2], trunkR[3], trunkR[4]], sides, bark, barkStyle)
      else if lod < 4 then t.tube([trunkP[1], trunkP[4]], [trunkR[1], trunkR[4]], sides, bark, barkStyle);
    end;
    var lo: TVec := [1e9, 1e9, 1e9]; var hi: TVec := [-1e9, -1e9, -1e9];
    for var k := 0 to blobC.Length - 1 do
      for var i := 0 to 2 do
      begin
        lo[i] := Min(lo[i], blobC[k][i] - blobR[k][i]);
        hi[i] := Max(hi[i], blobC[k][i] + blobR[k][i]);
      end;
    if lod <= 1 then
    begin
      var lv := 0;
      if lod = 0 then lv := 1;
      for var k := 0 to blobC.Length - 1 do
        t.blob(blobC[k], blobR[k], crown, mul3(leaf, 0.9 + 0.2 * hash(k, variant)), lv, k + variant * 3.1, lump, blobC, blobR, k);
    end
    else if lod = 2 then
    begin
      var m := Min(blobC.Length, 3);
      for var k := 0 to m - 1 do
      begin
        var gc: TVecArray := []; var gr: TVecArray := [];
        for var i := 0 to blobC.Length - 1 do
          if (i >= k) and ((i - k) mod m = 0) then
          begin
            gc.Add(blobC[i]);
            gr.Add(blobR[i]);
          end;
        var sum: TVec := [0.0, 0.0, 0.0];
        for var p in gc do sum := add3(sum, p);
        var c := mul3(sum, 1 / gc.Length);
        var r: TVec := [0.0, 0.0, 0.0];
        for var j := 0 to gc.Length - 1 do
          for var i := 0 to 2 do r[i] := Max(r[i], Abs(gc[j][i] - c[i]) * 0.6 + gr[j][i]);
        t.blob(c, mul3(r, 1.05), crown, leaf, 0, k + variant * 3.1, lump, [], [], 0);
      end;
    end
    else t.blob(mul3(add3(lo, hi), 0.5), mul3(sub3(hi, lo), 0.52), crown, mul3(leaf, 0.95), ilevel, variant, lump * 0.6, [], [], 0);
    dh := hi[1];
    dr := Max(hi[0] - lo[0], hi[2] - lo[2]) * 0.5;
  end;
  result := TTreeGrown.Create;
  result.tb := t;
  result.height := dh;
  result.crownR := dr;
end;

function enc(c: Float): Float; begin result := MathRound(Sqrt(clamp(c, 0, 1)) * 255); end;

function buildTreeMeshes: Variant;
begin
  var parts: array of TTreeBuilder := [];
  var dims := NewArr;
  var nv := 0; var ni := 0;
  for var s := 0 to TREE_SPECIES - 1 do
    for var v := 0 to VARIANTS - 1 do
      for var l := 0 to LODS - 1 do
      begin
        // the farthest level is an impostor (impostor.rs): one camera-facing
        // quad showing pictures of the full tree (sw.detail.impostor)
        if l = LODS - 1 then
        begin
          var q := TTreeBuilder.Create;
          q.ii := [0, 1, 2, 0, 2, 3];
          q.impostor := true;
          for var c in [V2(-1, 0), V2(1, 0), V2(1, 1), V2(-1, 1)] do q.sv([c[0], c[1], 0.0], [0.0, 0.0, 1.0], [1.0, 1.0, 1.0], 1, 1, 0);
          parts.Add(q);
          nv := nv + 4;
          ni := ni + 6;
          continue;
        end;
        var g := grow(s, v, l);
        if l = 0 then dims.push(O(['height', g.height, 'crownR', g.crownR]));
        parts.Add(g.tb);
        nv := nv + g.tb.count;
        ni := ni + g.tb.ii.Length;
      end;
  var verts := U32(nv * TVW);
  var f32, u8, i8: Variant;
  asm
    @f32 = new Float32Array((@verts).buffer);
    @u8 = new Uint8Array((@verts).buffer);
    @i8 = new Int8Array((@verts).buffer);
  end;
  var idx := U32(ni);
  var meshes := NewArr;
  var vo := 0; var io := 0;
  for var tb in parts do
  begin
    meshes.push(O(['first', io, 'count', tb.ii.Length, 'base', vo]));
    for var k := 0 to tb.count - 1 do
    begin
      var pos := tb.vpos[k]; var nrm := tb.vnrm[k]; var col := tb.vcol[k];
      var o := vo * TVW;
      f32[o] := pos[0];
      f32[o + 1] := pos[1];
      f32[o + 2] := pos[2];
      var b := o * 4;
      i8[b + 12] := MathRound(clamp(nrm[0], -1, 1) * 127);
      i8[b + 13] := MathRound(clamp(nrm[1], -1, 1) * 127);
      i8[b + 14] := MathRound(clamp(nrm[2], -1, 1) * 127);
      u8[b + 16] := enc(col[0]);
      u8[b + 17] := enc(col[1]);
      u8[b + 18] := enc(col[2]);
      if tb.vleaf[k] <> 0 then u8[b + 19] := 255 else u8[b + 19] := 0;
      u8[b + 20] := MathRound(clamp(tb.vao[k], 0, 1) * 255);
      u8[b + 21] := tb.vsty[k] * 60;
      u8[b + 22] := MathRound(clamp(pos[1] / 30, 0, 1) * 255);
      // (aux.w: 1 on an impostor's quad)
      if tb.impostor then u8[b + 23] := 255 else u8[b + 23] := 0;
      vo := vo + 1;
    end;
    var ix := tb.ii;
    idx.set(ix, io);
    io := io + tb.ii.Length;
  end;
  // the full-detail meshes, for the impostor bake: parts[(s * VARIANTS + v) * LODS]
  var full := NewArr;
  for var k := 0 to TREE_SPECIES * VARIANTS - 1 do full.push(meshes[k * LODS]);
  result := O(['verts', verts, 'idx', idx, 'meshes', meshes, 'dims', dims, 'full', full]);
end;

// ---------------------------------------------------------------- placement
function speciesWeights(lat, lon, elev: Float; urban, arid, scrub: Boolean): TFloatArray;
begin
  var alat := Abs(lat);
  var eff := alat + Max(elev, 0) / 140;
  var w: TFloatArray := [];
  for var k := 0 to TREE_SPECIES - 1 do w.Add(0);
  var california := (lon > -125) and (lon < -114) and (lat > 32) and (lat < 42);
  var med := (lon > -10) and (lon < 45) and (lat > 30) and (lat < 46);
  var australia := (lon > 110) and (lon < 180) and (lat < -9);
  if eff > 68 then exit(w);
  if eff > 62 then
  begin
    w[SPRUCE] := 0.4;
    w[BIRCH] := 0.4;
    w[BUSH] := 0.3;
  end
  else if eff > 50 then
  begin
    w[SPRUCE] := 0.45;
    w[PINE] := 0.2;
    w[BIRCH] := 0.25;
    w[MAPLE] := 0.1;
    if urban then
    begin
      w[MAPLE] := w[MAPLE] + 0.4;
      w[OAK] := w[OAK] + 0.25;
    end;
  end
  else if (eff > 35) or (alat > 35) then
  begin
    var cold := clamp((eff - 40) / 10, 0, 1);
    w[OAK] := 0.32;
    w[MAPLE] := 0.3;
    w[PINE] := 0.1 + 0.1 * cold;
    w[SPRUCE] := 0.04 + 0.3 * cold;
    w[BIRCH] := 0.08;
    w[CYPRESS] := 0.03;
    w[BUSH] := 0.05;
    if urban then
    begin
      w[MAPLE] := w[MAPLE] + 0.3;
      w[SPRUCE] := w[SPRUCE] * 0.4;
    end;
  end
  else if alat > 23.5 then
  begin
    w[OAK] := 0.22;
    w[PINE] := 0.2;
    w[TROPICAL] := 0.1;
    w[CYPRESS] := 0.06;
    w[BUSH] := 0.14;
    w[MAPLE] := 0.12;
    w[GUM] := 0.05;
    if elev < 500 then
    begin
      if urban then w[PALM] := 0.3 else w[PALM] := 0.1;
    end;
  end
  else if elev < 1000 then
  begin
    w[TROPICAL] := 0.45;
    if urban then w[PALM] := 0.4 else w[PALM] := 0.22;
    w[MAPLE] := 0.2;
    w[BUSH] := 0.08;
  end
  else
  begin
    w[OAK] := 0.3;
    w[PINE] := 0.25;
    w[GUM] := 0.2;
    w[TROPICAL] := 0.15;
  end;
  if california then
  begin
    w[GUM] := w[GUM] + 0.22;
    w[CYPRESS] := w[CYPRESS] + 0.18;
    w[PINE] := w[PINE] + 0.15;
    w[SPRUCE] := w[SPRUCE] * 0.3;
    w[BIRCH] := 0;
    w[MAPLE] := w[MAPLE] * 0.6;
    if urban and (elev < 300) then w[PALM] := w[PALM] + 0.07;
  end;
  if med then
  begin
    w[CYPRESS] := w[CYPRESS] + 0.22;
    w[PINE] := w[PINE] + 0.2;
    w[BUSH] := w[BUSH] + 0.1;
    if (elev < 300) and (alat < 42) then
    begin
      if urban then w[PALM] := w[PALM] + 0.08 else w[PALM] := w[PALM] + 0.02;
    end;
  end;
  if australia then
  begin
    w[GUM] := w[GUM] + 0.9;
    w[SPRUCE] := 0;
    w[BIRCH] := 0;
  end;
  if arid then
  begin
    w[BUSH] := w[BUSH] * 3 + 0.3;
    var ss: TIntArray := [OAK, MAPLE, SPRUCE, BIRCH];
    for var s in ss do w[s] := w[s] * 0.4;
    if (alat < 36) and (elev < 800) then w[PALM] := w[PALM] + 0.15;
  end;
  if scrub then w[BUSH] := w[BUSH] * 2 + 1.2;
  result := w;
end;

// carriageway half widths (m) by road class, for keeping trees off the street
function ROAD_HW(cls: Variant): Float;
begin
  case Round(JNum(cls)) of
    RC_MOTORWAY: result := 8;
    RC_TRUNK: result := 6.5;
    RC_PRIMARY: result := 5.5;
    RC_SECONDARY: result := 4.5;
    RC_TERTIARY: result := 4;
    RC_MINOR: result := 3.2;
    RC_SERVICE: result := 2.2;
    RC_TRACK: result := 1.6;
    RC_PATH: result := 0.8;
    RC_RAIL: result := 3;
  else result := 3;
  end;
  if IsNullish(cls) then result := 3;
end;

// clear strip (m) round an airfield's boundary where no trees grow
const AIRFIELD_CLEAR_M = 150;

function blockMask(cx: TCtx; vt: Variant): Variant;
begin
  var ext := cx.ext;
  var block := U8(RASTER * RASTER);
  var pxM := (cx.unitM * ext) / RASTER;
  var setb := procedure (i: Integer) begin block[i] := 1; end;
  for var i := 0 to ArrLen(vt.roads) - 1 do
  begin
    var r := vt.roads[i];
    if JNum(r.brunnel) <> 2 then thickLine(r.pts, RASTER / ext, ROAD_HW(r.cls) / pxM + 0.5, RASTER, setb);
  end;
  for var i := 0 to ArrLen(vt.water) - 1 do mvtRaster(block, RASTER, ext, vt.water[i][1], 1);
  for var i := 0 to ArrLen(vt.landuse) - 1 do
    if JNum(vt.landuse[i][0]) = LU_OPEN then mvtRaster(block, RASTER, ext, vt.landuse[i][1], 1);
  for var i := 0 to ArrLen(vt.aeroPolys) - 1 do
  begin
    var kind := vt.aeroPolys[i][0]; var rings := vt.aeroPolys[i][1];
    mvtRaster(block, RASTER, ext, rings, 1);
    // (web port, not in Rust) an airfield keeps its surroundings clear too:
    // a strip round its boundary, as the obstacle-free zones round a real one
    var r0: Variant := null;
    if ArrLen(rings) > 0 then r0 := rings[0];
    if (JNum(kind) = AP_GROUNDS) and Truthy(r0) and (ArrLen(r0) > 2) then
    begin
      var closed := r0.slice();
      closed.push(r0[0]);
      thickLine(closed, RASTER / ext, AIRFIELD_CLEAR_M / pxM, RASTER, setb);
    end;
  end;
  for var i := 0 to ArrLen(vt.aeroLines) - 1 do
  begin
    var l := vt.aeroLines[i];
    var extra: Float := 20;
    if Truthy(l.runway) then extra := 75;
    var hw := (JNum(l.width) * 0.5 + extra) / pxM;
    var pts := NewArr;
    for var k := 0 to ArrLen(l.pts) - 1 do pts.push(l.pts[k].slice());
    if Truthy(l.runway) and (ArrLen(pts) >= 2) then
    begin
      // and the approach and climb-out beyond each end
      var a := pts[0]; var b := pts[ArrLen(pts) - 1];
      var dl := Hypot2(JNum(b[0]) - JNum(a[0]), JNum(b[1]) - JNum(a[1]));
      if not ((dl > 0) or (dl < 0)) then dl := 1;
      var k := 450 / cx.unitM / dl;
      var d0 := (JNum(b[0]) - JNum(a[0])) * k; var d1 := (JNum(b[1]) - JNum(a[1])) * k;
      pts[0] := V2(JNum(a[0]) - d0, JNum(a[1]) - d1);
      pts[ArrLen(pts) - 1] := V2(JNum(b[0]) + d0, JNum(b[1]) + d1);
    end;
    thickLine(pts, RASTER / ext, hw, RASTER, setb);
  end;
  result := block;
end;

function packTree(variant: Integer; scale, yaw: Float; const tint: TFloatArray): Float;
begin
  var s := clamp(MathRound(((scale - 0.3) / 1.6) * 63), 0, 63);
  var y := Round(MathRound((yaw / TAU) * 32)) and 31;
  var q := function (t: Float; bits: Integer): Float
    begin
      var m := (1 shl bits) - 1;
      result := clamp(MathRound((t / 2.2) * m), 0, m);
    end;
  var q0 := q(tint[0], 5); var q1 := q(tint[1], 6); var q2 := q(tint[2], 5);
  asm @result = ((@variant) | ((@s) << 5) | ((@y) << 11) | ((@q0) << 16) | ((@q1) << 21) | ((@q2) << 27)) >>> 0; end;
end;

function unpackTree(k: Float): Variant;
begin
  var t := TAU;
  asm
    @result = {
      variant: (@k) & 31,
      scale: 0.3 + ((((@k) >>> 5) & 63) / 63) * 1.6,
      yaw: ((((@k) >>> 11) & 31) / 32) * (@t),
      tint: [((((@k) >>> 16) & 31) / 31) * 2.2, ((((@k) >>> 21) & 63) / 63) * 2.2, ((((@k) >>> 27) & 31) / 31) * 2.2],
    };
  end;
end;

function treeSeed(x, y: Integer): Integer;
begin
  asm @result = (Math.imul(@x, 7919) ^ Math.imul(@y, 104729)) >>> 0; end;
end;

function cellSeed(ix, iy, tseed: Integer): Integer;
begin
  asm @result = (((@ix) + Math.imul(@iy, 8191)) ^ (@tseed)) >>> 0; end;
end;

function placeTrees(cx: TCtx; vt: Variant; hoods: THoods; built: Variant; density: Float = 1): Variant;
var
  at: Variant;

  function lum(x, y: Integer): Float;
  begin
    var o := (Min(y, ATLAS - 1) * ATLAS + Min(x, ATLAS - 1)) * 4;
    result := (JNum(at[o]) + JNum(at[o + 1]) + JNum(at[o + 2])) / 3;
  end;

begin
  var ext := cx.ext;
  var cover := U8(RASTER * RASTER);
  var wants: TIntArray := [LC_GRASS, LC_FARM, LC_WET, LC_SCRUB, LC_WOOD, LC_BARE, LC_ROCK];
  for var want in wants do
    for var i := 0 to ArrLen(vt.landcover) - 1 do
      if JNum(vt.landcover[i][0]) = want then mvtRaster(cover, RASTER, ext, vt.landcover[i][1], want, 'set');
  var block := blockMask(cx, vt);
  at := cx.atlasPx;
  // "treeness" of each satellite pixel: vegetation that is dark and rough (canopy)
  var treeness := F32(ATLAS * ATLAS);
  var gsum: Float := 0;
  for var y := 0 to ATLAS - 1 do
    for var x := 0 to ATLAS - 1 do
    begin
      var o := (y * ATLAS + x) * 4;
      var g := greenness(JNum(at[o]), JNum(at[o + 1]), JNum(at[o + 2]));
      gsum := gsum + g;
      if g <= 0 then continue;
      var s: Float := 0; var s2: Float := 0;
      for var dy := -1 to 1 do
        for var dx := -1 to 1 do
        begin
          var l := lum(Max(x + dx, 0), Max(y + dy, 0));
          s := s + l;
          s2 := s2 + l * l;
        end;
      var m9 := s / 9;
      var sd := Sqrt(Max(s2 / 9 - m9 * m9, 0));
      var dark := clamp((150 - s / 9) / 55, 0, 1);
      treeness[y * ATLAS + x] := g * (0.2 + 0.8 * clamp((sd - 3) / 8, 0, 1)) * (0.35 + 0.65 * dark);
    end;
  // without imagery, fall back to the land cover alone
  var noImg := cx.noImage;
  var arid := not noImg and (gsum / (ATLAS * ATLAS) < 0.035);
  var urbanTile := hoods.meanCover > 0.06;
  var widthM := ext * cx.unitM;
  var CELL := 6.4 / Sqrt(Max(density, 0.05));
  var n := Ceil(widthM / CELL);
  var tseed := treeSeed(cx.id.x, cx.id.y);
  var outP: TVecArray := []; var outK: TFloatArray := [];
  var lf := LEAF;
  for var iy := 0 to n - 1 do
    for var ix := 0 to n - 1 do
    begin
      var s := cellSeed(ix, iy, tseed);
      var m: TVec := [(ix + hash(s, 1)) * CELL - widthM * 0.5, (iy + hash(s, 2)) * CELL - widthM * 0.5];
      var p := cx.units(m);
      if (p[0] < 0) or (p[1] < 0) or (p[0] >= ext) or (p[1] >= ext) then continue;
      var rx := Floor((p[0] / ext) * RASTER); var ry := Floor((p[1] / ext) * RASTER);
      var ri := Min(ry, RASTER - 1) * RASTER + Min(rx, RASTER - 1);
      if JNum(block[ri]) <> 0 then continue;
      var nearWall := false;
      for var dy := -1 to 1 do
      begin
        if nearWall then break;
        for var dx := -1 to 1 do
          if JNum(built[Round(clamp(ry + dy, 0, RASTER - 1)) * RASTER + Round(clamp(rx + dx, 0, RASTER - 1))]) <> 0 then
          begin
            nearWall := true;
            break;
          end;
      end;
      if nearWall then continue;
      var axp := Floor((p[0] / ext) * ATLAS); var ayp := Floor((p[1] / ext) * ATLAS);
      var tr := JNum(treeness[Min(ayp, ATLAS - 1) * ATLAS + Min(axp, ATLAS - 1)]);
      var img := cx.img(p);
      var g: Float := 0.5;
      if not noImg then g := greenness(img[0], img[1], img[2]);
      var lc := Round(JNum(cover[ri]));
      var dens: Float;
      case lc of
        LC_WOOD:
          if not noImg and (g < 0.02) and (lum(axp, ayp) > 150) then dens := 0.08 else dens := 0.5 + 0.45 * g;
        // (web port: grass and scrub a little thinner than Rust's 0.22 + 0.3 g
        // and tr^2 * 1.3; open country was coming out as woodland)
        LC_SCRUB: dens := 0.13 + 0.18 * g;
        LC_GRASS: dens := tr * tr * 0.8;
        LC_FARM: dens := tr * tr * tr * 0.5;
        LC_WET: dens := tr * 0.2;
        LC_BARE, LC_ROCK: dens := 0;
      else dens := tr * tr * 1.5;
      end;
      var hood := hoods.at(cx, p);
      // (web port: where houses stand, gardens and street trees, not woodland: Rust's
      // treeness alone filled green suburbs with forest. At most one tree per 150 m²
      // or so, fewer the more built up)
      if (lc <> LC_WOOD) and (hood.cover > 0.04) then dens := Min(dens, 0.28) * clamp(1.15 - 2 * hood.cover, 0.35, 1);
      if hash(s, 3) >= dens then continue;
      var ground := cx.ground(p);
      var urban := urbanTile and (lc <> LC_WOOD) and (hood.cover > 0.05);
      var w := speciesWeights(cx.lat, cx.lon, ground, urban, arid, lc = LC_SCRUB);
      // trees grow in stands: a slow noise field favours different species from place to place
      var total: Float := 0;
      for var k := 0 to TREE_SPECIES - 1 do
      begin
        var nz := vnoise(m[0] / 140 + k * 5.3, m[1] / 140, k * 1.7 + RT(tseed mod 97));
        w[k] := w[k] * (0.15 + 2.2 * nz * nz);
        total := total + w[k];
      end;
      if total <= 0 then continue;
      var pv := hash(s, 4) * total;
      var species := BUSH;
      for var k := 0 to TREE_SPECIES - 1 do
      begin
        if pv < w[k] then
        begin
          species := k;
          break;
        end;
        pv := pv - w[k];
      end;
      var variant := species * VARIANTS + (Floor(hash(s, 5) * VARIANTS) mod VARIANTS);
      var young := hash(s, 6);
      var cold := Abs(cx.lat) + Max(ground, 0) / 140 > 60;
      var kw: Float := 0.92;
      if lc = LC_WOOD then kw := 1.1;
      var kc: Float := 1;
      if cold then kc := 0.7;
      var scale := (0.58 + 0.7 * Pow(young, 0.8)) * kw * kc;
      // tint toward the canopy colour actually seen from above
      var bright := 0.82 + 0.36 * hash(s, 7);
      var tint: TFloatArray := [];
      for var k := 0 to 2 do
        if noImg then tint.Add(bright)
        else
        begin
          var lin := Pow(img[k] / 255, 2.2);
          var target := lf[species][k] * 0.55 + lin * 1.1 * 0.45;
          tint.Add(clamp(target / lf[species][k], 0.5, 1.8) * bright);
        end;
      outP.Add(cx.pos(p, ground - 0.2));
      outK.Add(packTree(variant, scale, hash(s, 8) * TAU, tint));
    end;
  // thin out evenly if a tile is wall-to-wall forest
  var keepP := outP; var keepK := outK;
  if outP.Length > MAX_TREES then
  begin
    var k := MAX_TREES / outP.Length;
    var c := 0;
    keepP := []; keepK := [];
    for var i := 0 to outP.Length - 1 do
    begin
      c := c + 1;
      if (hash(c, tseed) < k) and (keepP.Length < MAX_TREES) then
      begin
        keepP.Add(outP[i]);
        keepK.Add(outK[i]);
      end;
    end;
  end;
  var inst := F32(keepP.Length * 4);
  var u32: Variant;
  asm @u32 = new Uint32Array((@inst).buffer); end;
  for var i := 0 to keepP.Length - 1 do
  begin
    var p := keepP[i];
    inst[i * 4] := p[0];
    inst[i * 4 + 1] := p[1];
    inst[i * 4 + 2] := p[2];
    u32[i * 4 + 3] := keepK[i];
  end;
  result := O(['inst', inst, 'n', keepP.Length]);
end;

end.
