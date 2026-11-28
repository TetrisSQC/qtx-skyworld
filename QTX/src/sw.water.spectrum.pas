unit sw.water.spectrum;

// 1:1 port of NativeJS/src/water/spectrum.js
// Wind-driven ocean waves, CPU half (port of src/ocean.rs). The weather's
// wind (speed, direction) and the fetch shape a JONSWAP wind sea with
// Donelan-Banner directional spread plus a long swell. Three tiling cascades
// (250 m, 42 m and 6 m across, N x N each) are rebuilt every frame on the GPU
// by inverse FFT (water/ocean, ocean_wgsl); here: the spectrum's parameters,
// the slope variance each cascade's mips lose (the BRDF width, Bruneton et
// al. 2010), and a CPU copy of the largest cascade from the same random
// numbers, so a ditched aircraft rides the waves that are drawn.
// Pure (no GPU). JS `Spec` is TOceanSpec (TSpec is the aircraft's).

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  // Texels across each cascade (Rust: 256; 128 keeps the web FFT cheap).
  N = 128;
  // mip levels of a cascade texture (log2(N) + 1)
  MIPS = 8;
  // The ocean's coordinates wrap at a multiple of every tile size.
  WRAP = 3000;
  // Seconds after which the sea repeats.
  PERIOD = 256;

type
  TOceanSpec = class
  public
    wp, alpha, gamma, swp, sgamma, salpha, sbeta, tail: Float;
    dir, sdir: TVec;
    constructor Create(wind: Float; const adir, asdir: TVec; swellHs: Float);
    function tailAt(k: Float): Float;
    // energy per unit kx, ky (m^4), as ocean_wgsl `energy`
    function energy(kx, ky, k: Float): Float;
    function omni(k: Float): Float;
  end;

  TOcean = class
  public
    noise: Variant;
    wind: Float;
    dir, sdir: TVec;
    started: Boolean;
    spec: TOceanSpec;
    dt, t: Float;
    field: Variant;
    cam, east, north: TVec;
    off: TVec;
    hs: Float;
    // [cascade][mip] -> [xx, yy, xy, 0] (JS arrays)
    lost: Variant;
    ripple: TVec;
    lostFor: TVec;
    constructor Create;
    // Advance to time `time` (s) with the wind (m/s, compass direction it
    // blows from); sinlat at the camera; cam (planet frame), its east and
    // north, and off = the ocean's coordinates of the camera (wrapped at WRAP).
    procedure update(adt, time, awind, windFrom, sinlat: Float; const acam, aeast, anorth, aoff: TVec);
    // significant wave height, integrated over the cascades' bands
    procedure stats;
    // slope covariance each cascade's mip level loses, and the ripples' (ocean.rs `lost_slopes`)
    procedure lostSlopes;
    // cascade 0 on an M x M grid: [Dx, Dy, h] per texel (a Float32Array), as the GPU builds it
    function cpuField: Variant;
    // cascade 0 at ocean coordinates (m), bilinear
    function sample(px, py: Float): TVec;
    // height of the long waves (cascade 0, full strength) at planet-frame point p
    function height(const p: TVec): Float;
    // whitecap cover (Monahan & O'Muircheartaigh 1980)
    function whitecaps: Float;
  end;

// Tile sizes (m). Cascade 1 fits six times into cascade 0.
function SIZES: TVec;
// Sideways displacement as a share of the linear (Gerstner) amount.
function CHOP: TVec;
// Complex unit Gaussians, N x N per cascade (the same numbers on GPU and CPU): a Float32Array.
function noise: Variant;
// wavenumber band of cascade c (rad/m)
function band(c: Integer): TVec;
// in-place inverse FFT (positive exponent, unnormalised) of re/im runs of a power-of-two length
procedure ifft(re, im: Variant);

implementation

const
  FETCH = 200000;
  SWELL_L = 150;
  // CPU copy of cascade 0
  M = 64;

function GRAV: Float; begin result := 9.81; end;
function SQRT1_2: Float; begin asm @result = Math.SQRT1_2; end; end;

function SIZES: TVec; begin result := [250.0, RT(250) / 6, 6.0]; end;
function CHOP: TVec; begin result := [0.85, 0.9, 0.6]; end;
// Band edges (wavelength, m).
function BANDL: TVec; begin result := [25.0, 4.0]; end;

function noise: Variant;
begin
  var s := ToU32($9e3779b9);
  var next := function: Float
    begin
      // mulberry32
      s := ToU32(s + $6d2b79f5);
      var t := s;
      t := Imul(t xor Shr32(t, 15), t or 1);
      t := t xor (t + Imul(t xor Shr32(t, 7), t or 61));
      result := (ToU32(t xor Shr32(t, 14)) + 0.5) / 4294967296;
    end;
  var &out := F32(3 * N * N * 2);
  for var i := 0 to 3 * N * N - 1 do
  begin
    var u := next(); var v := next();
    var r := Sqrt(-2 * Ln(u)) * SQRT1_2;
    var a := 2 * PI * v;
    &out[2 * i] := r * Cos(a);
    &out[2 * i + 1] := r * Sin(a);
  end;
  result := &out;
end;

function smoothstep(a, b, x: Float): Float;
begin
  var t := Max(0, Min(1, (x - a) / (b - a)));
  result := t * t * (3 - 2 * t);
end;

function jonswap(w, wp, alpha, gamma: Float): Float;
begin
  if w <= 0 then exit(0);
  var sig: Float := 0.09;
  if w <= wp then sig := 0.07;
  var d := (w - wp) / (sig * wp);
  var x := Pow(wp / w, 4);
  result := (alpha * GRAV * GRAV) / Pow(w, 5) * Exp(-1.25 * x) * Pow(gamma, Exp(-0.5 * d * d));
end;

function spread(th, beta: Float): Float;
begin
  var b := Max(beta, 0.05);
  var c := CoshF(Min(b * Abs(th), 40));
  result := b / RT(2 * TanhF(b * PI) * c * c);
end;

function dbBeta(wr: Float): Float;
begin
  if wr < 0.95 then exit(2.61 * Pow(wr, 1.3));
  if wr < 1.6 then exit(2.28 * Pow(wr, -1.3));
  result := Pow(10, -0.4 + 0.8393 * Exp(-0.567 * Ln(wr * wr)));
end;

function angle(const a, b: TVec): Float;
begin
  result := ArcTan2(a[0] * b[1] - a[1] * b[0], a[0] * b[0] + a[1] * b[1]);
end;

function gammaGain(g: Float): Float;
begin
  result := 1 / (1 - 0.287 * Ln(g));
end;

{ TOceanSpec }

constructor TOceanSpec.Create(wind: Float; const adir, asdir: TVec; swellHs: Float);
begin
  var u := Max(wind, 0.5);
  wp := Max(22 * CbrtF((GRAV * GRAV) / (u * FETCH)), (0.855 * GRAV) / u);
  alpha := Max(0.076 * Pow((u * u) / (FETCH * GRAV), 0.22), 0.0081);
  gamma := 3.3;
  swp := Sqrt((GRAV * 2 * PI) / SWELL_L);
  sgamma := 5;
  var m0 := Pow(swellHs / 4, 2);
  salpha := (5 * Pow(swp, 4) * m0) / (GRAV * GRAV * gammaGain(sgamma));
  sbeta := 5;
  tail := Max(0.15, Min(1.3, 0.1 + u / 9));
  dir := adir;
  sdir := asdir;
end;

function TOceanSpec.tailAt(k: Float): Float;
begin
  result := 1 + (tail - 1) * smoothstep(2, 20, k);
end;

function TOceanSpec.energy(kx, ky, k: Float): Float;
begin
  var w := Sqrt(GRAV * k);
  var kh: TVec := [kx / k, ky / k];
  var e := jonswap(w, wp, alpha, gamma) * spread(angle(dir, kh), dbBeta(w / wp)) + jonswap(w, swp, salpha, sgamma) * spread(angle(sdir, kh), sbeta);
  result := (e * tailAt(k) * GRAV) / (2 * w) / k;
end;

function TOceanSpec.omni(k: Float): Float;
begin
  var w := Sqrt(GRAV * k);
  result := ((jonswap(w, wp, alpha, gamma) + jonswap(w, swp, salpha, sgamma)) * tailAt(k) * GRAV) / (2 * w);
end;

function band(c: Integer): TVec;
begin
  var bl := BANDL;
  if c = 0 then exit([0.0, (2 * PI) / bl[0]]);
  if c = 1 then exit([(2 * PI) / bl[0], (2 * PI) / bl[1]]);
  result := [(2 * PI) / bl[1], 1e9];
end;

procedure ifft(re, im: Variant);
begin
  var n := ArrLen(re);
  var j := 0;
  for var i := 1 to n - 1 do
  begin
    var bit := n shr 1;
    while (j and bit) <> 0 do
    begin
      j := j xor bit;
      bit := bit shr 1;
    end;
    j := j xor bit;
    if i < j then
    begin
      var tr := re[i]; re[i] := re[j]; re[j] := tr;
      var ti := im[i]; im[i] := im[j]; im[j] := ti;
    end;
  end;
  var len := 2;
  while len <= n do
  begin
    var ang := (2 * PI) / len;
    var half := len div 2;
    var s := 0;
    while s < n do
    begin
      for var k := 0 to half - 1 do
      begin
        var wc := Cos(ang * k); var ws := Sin(ang * k);
        var a := s + k; var b := s + k + half;
        var qr := JNum(re[b]) * wc - JNum(im[b]) * ws; var qi := JNum(re[b]) * ws + JNum(im[b]) * wc;
        re[b] := JNum(re[a]) - qr;
        im[b] := JNum(im[a]) - qi;
        re[a] := JNum(re[a]) + qr;
        im[a] := JNum(im[a]) + qi;
      end;
      s := s + len;
    end;
    len := len shl 1;
  end;
end;

{ TOcean }

// noise (inside TOcean the field `noise` hides it)
function noiseOf: Variant; begin result := noise; end;

function zeros4: Variant; begin result := Arr([0, 0, 0, 0]); end;

constructor TOcean.Create;
begin
  noise := noiseOf;
  wind := 5;
  dir := [1.0, 0.0];
  sdir := [1.0, 0.0];
  started := false;
  spec := TOceanSpec.Create(5, dir, dir, 0.8);
  dt := 0;
  t := 0;
  field := JNull;
  cam := [0.0, 0.0, 0.0];
  east := [1.0, 0.0, 0.0];
  north := [0.0, 1.0, 0.0];
  off := [0.0, 0.0];
  hs := 0;
  lost := NewArr;
  for var c := 0 to 2 do
  begin
    var l := NewArr;
    for var m := 0 to MIPS - 1 do l.push(zeros4);
    lost.push(l);
  end;
  ripple := [0.0, 0.0, 0.0, 0.0];
  lostFor := [NaN, NaN, NaN, NaN, NaN, NaN];
end;

function rot(const v: TVec; a: Float): TVec;
begin
  result := [v[0] * Cos(a) - v[1] * Sin(a), v[0] * Sin(a) + v[1] * Cos(a)];
end;

function nrm(const v, f: TVec): TVec;
begin
  var l := Hypot2(v[0], v[1]);
  if l > 1e-9 then result := [v[0] / l, v[1] / l] else result := f;
end;

procedure TOcean.update(adt, time, awind, windFrom, sinlat: Float; const acam, aeast, anorth, aoff: TVec);
begin
  var &to := ((windFrom + 180) * PI) / 180;
  var target: TVec := [Sin(&to), Cos(&to)];
  if not started then
  begin
    started := true;
    wind := awind;
    dir := target;
    sdir := rot(target, 0.6);
  end else
  begin
    // the sea takes a while to answer the wind
    var k := Max(0, Min(1, adt / 20));
    wind := wind + (awind - wind) * k;
    dir := nrm([dir[0] + (target[0] - dir[0]) * k, dir[1] + (target[1] - dir[1]) * k], target);
    var ks := Max(0, Min(1, adt / 600));
    var st := rot(target, 0.6);
    sdir := nrm([sdir[0] + (st[0] - sdir[0]) * ks, sdir[1] + (st[1] - sdir[1]) * ks], st);
  end;
  // the southern ocean and the far north run a bigger swell
  var swellHs := 0.7 + 0.6 * smoothstep(0.55, 0.85, Abs(sinlat)) + 0.02 * wind;
  spec := TOceanSpec.Create(wind, dir, sdir, swellHs);
  t := FMod(FMod(time, PERIOD) + PERIOD, PERIOD);
  dt := Max(adt, 0);
  cam := acam;
  east := aeast;
  north := anorth;
  off := aoff;
  stats;
  var key: TVec := [wind, dir[0], dir[1], sdir[0], sdir[1], swellHs];
  var moved := false;
  for var i := 0 to 5 do
  begin
    var a := key[i];
    var tol: Float := 0.01;
    if (i = 0) or (i = 5) then tol := 0.03 * Max(Abs(a), 1);
    if not (Abs(a - lostFor[i]) <= tol) then moved := true;
  end;
  if moved then
  begin
    lostFor := key;
    lostSlopes;
  end;
  field := JNull;
end;

procedure TOcean.stats;
begin
  var m0: Float := 0;
  var sz := SIZES;
  for var c := 0 to 2 do
  begin
    var ab := band(c);
    var lo := Max(ab[0], (2 * PI) / sz[c]); var hi := Min(ab[1], ((N / 2 - 1) * 2 * PI) / sz[c]);
    if hi <= lo then continue;
    var steps := 64;
    var la := Ln(lo); var lb := Ln(hi);
    for var i := 0 to steps - 1 do
    begin
      var k := Exp(la + ((lb - la) * (i + 0.5)) / steps);
      m0 := m0 + (spec.omni(k) * k * (lb - la)) / steps;
    end;
  end;
  hs := 4 * Sqrt(m0);
end;

function keepF(u: Float; m: Integer): Float;
begin
  var s := Pow(2, m);
  var h := Sin(0.5 * u);
  var d: Float := 1;
  if not ((m = 0) or (Abs(h) < 1e-9)) then d := Sin(0.5 * s * u) / (s * h);
  result := (d * d * (2 + Cos(s * u))) / 3;
end;

procedure TOcean.lostSlopes;
begin
  var ML := MIPS;
  var h := N div 2;
  var kt: array of TFloatArray := [];
  for var nn := 1 - h to h - 1 do
  begin
    var row: TFloatArray := [];
    for var m := 0 to ML - 1 do row.Add(keepF((2 * PI * nn) / N, m));
    kt.Add(row);
  end;
  var sz := SIZES;
  for var c := 0 to 2 do
  begin
    var dk := (2 * PI) / sz[c];
    var kb := band(c);
    var klo := kb[0]; var khi := kb[1];
    var tot: TFloatArray := [0.0, 0.0, 0.0];
    var kept: array of TFloatArray := [];
    for var m := 0 to ML - 1 do kept.Add([0.0, 0.0, 0.0]);
    for var ny := 1 - h to h - 1 do
      for var nx := 1 - h to h - 1 do
      begin
        var r := Max(Abs(nx), Abs(ny));
        var st := 4;
        if r <= 16 then st := 1 else if r <= 32 then st := 2;
        if ((nx mod st) <> 0) or ((ny mod st) <> 0) then continue;
        var kx := nx * dk; var ky := ny * dk;
        var k := Hypot2(kx, ky);
        if (k <= 0) or (k < klo) or (k >= khi) then continue;
        var e := spec.energy(kx, ky, k) * dk * dk * st * st;
        var v: TFloatArray := [kx * kx * e, ky * ky * e, kx * ky * e];
        var ax := kt[nx + h - 1]; var ay := kt[ny + h - 1];
        for var i := 0 to 2 do tot[i] := tot[i] + v[i];
        for var m := 0 to ML - 2 do
        begin
          var f := ax[m] * ay[m];
          for var i := 0 to 2 do kept[m][i] := kept[m][i] + v[i] * f;
        end;
      end;
    for var m := 0 to ML - 1 do
    begin
      var l: TFloatArray;
      if m = ML - 1 then l := [0.0, 0.0, 0.0] else l := kept[m];
      lost[c][m] := Arr([Max(tot[0] - l[0], 0), Max(tot[1] - l[1], 0), tot[2] - l[2], 0]);
    end;
  end;
  // ripples: everything outside the finest grid, up to capillary waves
  var edge := ((h - 0.5) * 2 * PI) / sz[2];
  var la := Ln(edge); var lb := Ln(RT(1200));
  var nk := 32; var nt := 32;
  var rp: TFloatArray := [0.0, 0.0, 0.0];
  for var i := 0 to nk - 1 do
  begin
    var k := Exp(la + ((lb - la) * (i + 0.5)) / nk);
    var dk := (k * (lb - la)) / nk;
    for var j := 0 to nt - 1 do
    begin
      var th := (2 * PI * (j + 0.5)) / nt;
      var kx := Cos(th) * k; var ky := Sin(th) * k;
      if Max(Abs(kx), Abs(ky)) <= edge then continue;
      var e := (spec.energy(kx, ky, k) * k * dk * 2 * PI) / nt;
      rp[0] := rp[0] + kx * kx * e;
      rp[1] := rp[1] + ky * ky * e;
      rp[2] := rp[2] + kx * ky * e;
    end;
  end;
  ripple := [rp[0], rp[1], rp[2], 0];
end;

function TOcean.cpuField: Variant;
begin
  var L := SIZES[0];
  var dk := (2 * PI) / L;
  var kb := band(0);
  var klo := kb[0]; var khi := kb[1];
  var wq := (2 * PI) / PERIOD;
  var h := M div 2;
  var dRe := F64(M * M); var dIm := F64(M * M); var hRe := F64(M * M); var hIm := F64(M * M);
  var nz := noise;
  var a := dk * SQRT1_2;
  for var cy := 0 to M - 1 do
    for var cx := 0 to M - 1 do
    begin
      var nx := cx - h; var ny := cy - h;
      var kx := nx * dk; var ky := ny * dk;
      var k := Hypot2(kx, ky);
      if (k < klo) or (k >= khi) or (k <= 0) then continue;
      var gx := nx + N div 2; var gy := ny + N div 2;
      var ip := gy * N + gx; var im := ((N - gy) and (N - 1)) * N + ((N - gx) and (N - 1));
      var ap := Sqrt(spec.energy(kx, ky, k)) * a;
      var am := Sqrt(spec.energy(-kx, -ky, k)) * a;
      var w := MathFloor(Sqrt(GRAV * k * (1 + (k * k) / 136900)) / wq) * wq;
      var s := Sin(w * t); var c := Cos(w * t);
      var hp0 := JNum(nz[2 * ip]) * ap; var hp1 := JNum(nz[2 * ip + 1]) * ap;
      var hm0 := JNum(nz[2 * im]) * am; var hm1 := -JNum(nz[2 * im + 1]) * am;
      var hr := hp0 * c - hp1 * s + hm0 * c + hm1 * s;
      var hi := hp0 * s + hp1 * c - hm0 * s + hm1 * c;
      var ix := kx / k; var iy := ky / k;
      var dx0 := -hi * ix; var dx1 := hr * ix; var dy0 := -hi * iy; var dy1 := hr * iy;
      var o := cy * M + cx;
      dRe[o] := dx0 - dy1;
      dIm[o] := dx1 + dy0;
      hRe[o] := hr;
      hIm[o] := hi;
    end;
  var re := F64(M); var imv := F64(M);
  var pairs := Arr([Arr([dRe, dIm]), Arr([hRe, hIm])]);
  for var pi_ := 0 to 1 do
  begin
    var RR := pairs[pi_][0]; var II := pairs[pi_][1];
    for var y := 0 to M - 1 do
    begin
      for var x := 0 to M - 1 do begin re[x] := RR[y * M + x]; imv[x] := II[y * M + x]; end;
      ifft(re, imv);
      for var x := 0 to M - 1 do begin RR[y * M + x] := re[x]; II[y * M + x] := imv[x]; end;
    end;
    for var x := 0 to M - 1 do
    begin
      for var y := 0 to M - 1 do begin re[y] := RR[y * M + x]; imv[y] := II[y * M + x]; end;
      ifft(re, imv);
      for var y := 0 to M - 1 do begin RR[y * M + x] := re[y]; II[y * M + x] := imv[y]; end;
    end;
  end;
  var f := F32(M * M * 3);
  var ch := CHOP;
  for var y := 0 to M - 1 do
    for var x := 0 to M - 1 do
    begin
      var sg: Float := 1;
      if ((x + y) and 1) <> 0 then sg := -1;
      var o := y * M + x;
      f[o * 3] := JNum(dRe[o]) * sg * ch[0];
      f[o * 3 + 1] := JNum(dIm[o]) * sg * ch[0];
      f[o * 3 + 2] := JNum(hRe[o]) * sg;
    end;
  result := f;
end;

function TOcean.sample(px, py: Float): TVec;
begin
  if not Truthy(field) then field := cpuField;
  var f := field;
  var sz0 := SIZES[0];
  var s := M / sz0;
  var ux := (px - sz0 / (2 * N)) * s; var uy := (py - sz0 / (2 * N)) * s;
  var x0 := Floor(ux); var y0 := Floor(uy);
  var fx := ux - x0; var fy := uy - y0;
  var atf := function (i, j: Integer): Integer
    begin
      result := ((((j mod M) + M) mod M) * M + (((i mod M) + M) mod M)) * 3;
    end;
  var a := atf(x0, y0); var b := atf(x0 + 1, y0); var c := atf(x0, y0 + 1); var d := atf(x0 + 1, y0 + 1);
  result := [0.0, 0.0, 0.0];
  for var i := 0 to 2 do
    result[i] := (JNum(f[a + i]) * (1 - fx) + JNum(f[b + i]) * fx) * (1 - fy) + (JNum(f[c + i]) * (1 - fx) + JNum(f[d + i]) * fx) * fy;
end;

function TOcean.height(const p: TVec): Float;
begin
  if not started then exit(0);
  var v: TVec := [p[0] - cam[0], p[1] - cam[1], p[2] - cam[2]];
  var x: TVec := [v[0] * east[0] + v[1] * east[1] + v[2] * east[2] + off[0], v[0] * north[0] + v[1] * north[1] + v[2] * north[2] + off[1]];
  var x0 := x;
  for var i := 0 to 3 do
  begin
    var d := sample(x0[0], x0[1]);
    x0 := [x[0] - d[0], x[1] - d[1]];
  end;
  result := sample(x0[0], x0[1])[2];
end;

function TOcean.whitecaps: Float;
begin
  result := Min(3.84e-6 * Pow(Max(wind, 0), 3.41), 0.3);
end;

end.
