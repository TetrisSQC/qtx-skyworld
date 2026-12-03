unit sw.gust;

// 1:1 port of NativeJS/src/gust.js
// Turbulence as a field in space (port of src/gust.rs): a frozen von Kármán
// gust field that drifts with the wind, which the aircraft flies through. Any
// point can be sampled, so every part of the airframe (probes at the CG,
// along each wing, at the nose and at the tail: gustProbes) feels the gust
// where it is. What a gust does to the aircraft then comes from its geometry
// rather than from tuned gains: a vertical gust that differs from one wing
// tip to the other rolls it, one that differs from the nose to the tail
// pitches it, a side gust that differs along the fuselage yaws it, and a big
// airframe spans many small eddies and averages them out.
//
// The field is a sum of random Fourier modes (Kraichnan's method): plane
// waves of velocity across log-spaced wavenumber shells, each shell holding
// two orthogonal triads so the gusts are isotropic per component, each wave's
// velocity perpendicular to its wavevector so the air is incompressible. The
// shells' amplitudes follow the von Kármán energy spectrum for the length
// scale and intensity the weather asks for (MIL-HDBK-1797 / MIL-F-8785C),
// separately for the horizontal and the vertical gusts. Changing the scale or
// intensity only changes the amplitudes, never where the waves are, so the
// field never jumps. The eddies also turn over slowly (each wave's phase
// drifts at about the speed of its own eddy), so air that is not moving
// still gusts.
//
// References: Kraichnan, "Diffusion by a random velocity field", Phys.
// Fluids 13 (1970); MIL-HDBK-1797 §B.4.9 (von Kármán form, L' = 1.339 L);
// Etkin, Dynamics of Atmospheric Flight, ch. 13.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec;

const
  // wavenumber shells, log-spaced from a 6 km wavelength to 2 m
  GUST_SHELLS = 30;
  // waves per shell: two orthogonal triads
  GUST_PER = 6;
  GUST_WAVES = GUST_SHELLS * GUST_PER;
  WING_STATIONS = 4;
  PROBES = 1 + 2 * WING_STATIONS + 2;

type
  TGustField = class
  public
    k, dk: Variant;                 // Float64Array(SHELLS)
    kx, ky, kz, px, py, pz: Variant; // Float64Array(WAVES)
    phase, turn: Variant;
    // each wave's amplitude (m/s) for the horizontal and the vertical gusts this instant
    ampH, ampW: Variant;
    chord: Float;
    shLen, swLen: Float;
    shArr, swArr: Variant;
    // how far the air mass has moved with the wind (planet frame, m): the field is frozen in the air
    drift: TVec;
    // chord: the lifting surfaces' mean chord (m; 0 for the air itself): eddies much smaller than it barely lift a wing (Sears)
    constructor Create(seed: Float = 0; achord: Float = 0);
    // The intensity (RMS, m/s) and length scale (m) of the horizontal and the vertical gusts the weather asks for here.
    procedure setAir(sigmaH, lenH, sigmaW, lenW: Float);
    // Carry the field along with the air (wind, planet frame m/s) and let its eddies turn over at the intensity sigma (m/s).
    procedure advance(dt: Float; const wind: TVec; sigma: Float);
    // The gust (planet frame, m/s) at pos (planet frame), up the local vertical.
    function at(const pos, up: TVec): TVec;
    // whether there is any turbulence to sample
    function calm: Boolean;
  end;

// Where the gust field is sampled on an airframe (body frame), from its
// geometry alone (plane.rs gust_probes): the CG, the wing's quarter chord at
// stations along each half (left, then right), the nose and the tail.
function gustProbes(spec: TSpec): TVecArray;

implementation

// splitmix64, for laying the waves out from a seed (as gust.rs does, so a seed gives the same field)
type
  TMix = class
  public
    s: Variant; // BigInt
    constructor Create(seed: Float);
    function unit_: Float;
    // a uniformly random rotation (Shoemake): [x, y, z, w]
    function rotation: TVec;
  end;

constructor TMix.Create(seed: Float);
begin
  asm
    @s = BigInt.asUintN(64, BigInt.asUintN(64, BigInt(@seed)) ^ BigInt('0x6a09e667f3bcc909'));
  end;
end;

function TMix.unit_: Float;
begin
  var st := s;
  asm
    {
      const M = BigInt.asUintN;
      @st = M(64, @st + BigInt('0x9e3779b97f4a7c15'));
      let z = @st;
      z = M(64, (z ^ (z >> BigInt(30))) * BigInt('0xbf58476d1ce4e5b9'));
      z = M(64, (z ^ (z >> BigInt(27))) * BigInt('0x94d049bb133111eb'));
      z = z ^ (z >> BigInt(31));
      @result = Number(z >> BigInt(11)) / Math.pow(2, 53);
    }
  end;
  s := st;
end;

function TMix.rotation: TVec;
begin
  var u1 := unit_;
  var u2 := unit_ * TAU;
  var u3 := unit_ * TAU;
  var a := Sqrt(1 - u1);
  var b := Sqrt(u1);
  var q: TVec := [a * Sin(u2), a * Cos(u2), b * Sin(u3), b * Cos(u3)];
  var l := hypot4(q[0], q[1], q[2], q[3]);
  result := [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
end;

// v rotated by the unit quaternion q = [x, y, z, w]
function rotQ(const q, v: TVec): TVec;
begin
  var x := q[0];
  var y := q[1];
  var z := q[2];
  var w := q[3];
  var tx := 2 * (y * v[2] - z * v[1]);
  var ty := 2 * (z * v[0] - x * v[2]);
  var tz := 2 * (x * v[1] - y * v[0]);
  result := [v[0] + w * tx + RT(y * tz - z * ty), v[1] + w * ty + RT(z * tx - x * tz), v[2] + w * tz + RT(x * ty - y * tx)];
end;

function Sq(x: Float): Float;
begin
  asm @result = (@x) ** 2; end;
end;

// The share of the variance in each shell for a von Kármán spectrum of length scale len (m), summed to 1.
function shares(k, dk: Variant; len: Float): Variant;
begin
  var lp := 1.339 * Max(len, 1);
  var s := F64(GUST_SHELLS);
  var sum: Float := 0;
  for var i := 0 to GUST_SHELLS - 1 do
  begin
    var kv: Float := k[i];
    var x2 := Sq(kv * lp);
    var dkv: Float := dk[i];
    var v := (x2 * x2) / Pow(1 + x2, RT(17) / 6) * dkv;
    s[i] := v;
    sum := sum + v;
  end;
  var den := Max(sum, 1e-30);
  for var i := 0 to GUST_SHELLS - 1 do
  begin
    var v: Float := s[i];
    s[i] := v / den;
  end;
  result := s;
end;

constructor TGustField.Create(seed: Float = 0; achord: Float = 0);
begin
  var r := TMix.Create(seed);
  var kmin := TAU / 6000;
  var kmax := TAU / 2;
  var ratio := Ln(kmax / kmin) / (GUST_SHELLS - 1);
  k := F64(GUST_SHELLS);
  dk := F64(GUST_SHELLS);
  kx := F64(GUST_WAVES);
  ky := F64(GUST_WAVES);
  kz := F64(GUST_WAVES);
  px := F64(GUST_WAVES);
  py := F64(GUST_WAVES);
  pz := F64(GUST_WAVES);
  phase := F64(GUST_WAVES);
  turn := F64(GUST_WAVES);
  var n := 0;
  for var i := 0 to GUST_SHELLS - 1 do
  begin
    var ki := kmin * Exp(ratio * i);
    k[i] := ki;
    // (the shell covers half a step either side, in log space)
    dk[i] := ki * 2 * SinhF(0.5 * ratio);
    for var t := 0 to GUST_PER div 3 - 1 do
    begin
      // an orthonormal triad turned at random: each wave runs along one axis
      // and moves the air along the next, so across the three the velocity
      // covers every direction equally
      var q := r.rotation;
      var e: TVecArray := [rotQ(q, [1.0, 0.0, 0.0]), rotQ(q, [0.0, 1.0, 0.0]), rotQ(q, [0.0, 0.0, 1.0])];
      for var a := 0 to 2 do
      begin
        // each shell's wavenumber jittered a little, so no two triads share it
        var kk := ki * Exp(ratio * (r.unit_ - 0.5));
        var p := e[(a + 1) mod 3];
        kx[n] := e[a][0] * kk;
        ky[n] := e[a][1] * kk;
        kz[n] := e[a][2] * kk;
        px[n] := p[0];
        py[n] := p[1];
        pz[n] := p[2];
        phase[n] := r.unit_ * TAU;
        var sp := 0.2 + 0.3 * r.unit_;
        var sg: Float := 1;
        if r.unit_ < 0.5 then sg := -1;
        turn[n] := kk * sp * sg;
        n := n + 1;
      end;
    end;
  end;
  ampH := F64(GUST_SHELLS);
  ampW := F64(GUST_SHELLS);
  chord := Max(achord, 0);
  shLen := NaN;
  shArr := JNull;
  swLen := NaN;
  swArr := JNull;
  drift := [0.0, 0.0, 0.0];
end;

procedure TGustField.setAir(sigmaH, lenH, sigmaW, lenW: Float);
begin
  if not (shLen = lenH) then
  begin
    shLen := lenH;
    shArr := shares(k, dk, lenH);
  end;
  if not (swLen = lenW) then
  begin
    swLen := lenW;
    swArr := shares(k, dk, lenW);
  end;
  var sh := shArr;
  var sw := swArr;
  // each wave carries a²/2 of variance along its direction; a shell's two triads put 2 · a²/2 on every component
  var per: Float := GUST_PER div 3;
  for var i := 0 to GUST_SHELLS - 1 do
  begin
    // the Sears function: a wing in a sinusoidal gust of reduced frequency
    // k c / 2 lifts as |S| ≈ 1 / √(1 + 2π k c/2) of the quasi-steady value
    var ki: Float := k[i];
    var sears := 1 / Sqrt(1 + PI * ki * chord);
    var shi: Float := sh[i];
    var swi: Float := sw[i];
    ampH[i] := Max(sigmaH, 0) * Sqrt((2 * shi) / per) * sears;
    ampW[i] := Max(sigmaW, 0) * Sqrt((2 * swi) / per) * sears;
  end;
end;

procedure TGustField.advance(dt: Float; const wind: TVec; sigma: Float);
begin
  // (never reset: that would jump the gust at every probe at once)
  drift[0] := drift[0] + wind[0] * dt;
  drift[1] := drift[1] + wind[1] * dt;
  drift[2] := drift[2] + wind[2] * dt;
  var s := Min(Max(sigma, 0), 15) * dt;
  var ph := phase;
  var tu := turn;
  var tw := TAU;
  asm
    for (let n = 0; n < 180; n++) {
      let x = (@ph)[n] + (@tu)[n] * @s;
      if (x >= @tw || x < 0) x -= @tw * Math.floor(x / @tw);
      (@ph)[n] = x;
    }
  end;
end;

function TGustField.at(const pos, up: TVec): TVec;
begin
  // (planet-frame positions are millions of metres out: the phase is taken
  // relative to the drift in float64, which Math.cos reduces exactly)
  var x := pos[0] - drift[0];
  var y := pos[1] - drift[1];
  var z := pos[2] - drift[2];
  var fkx := kx; var fky := ky; var fkz := kz;
  var fpx := px; var fpy := py; var fpz := pz;
  var fph := phase; var fah := ampH; var faw := ampW;
  asm
    {
      let hx = 0, hy = 0, hz = 0, wx = 0, wy = 0, wz = 0;
      const kx = @fkx, ky = @fky, kz = @fkz, px = @fpx, py = @fpy, pz = @fpz, phase = @fph, ampH = @fah, ampW = @faw;
      const x = @x, y = @y, z = @z, up = @up;
      for (let i = 0; i < 30; i++) {
        const ah = ampH[i], aw = ampW[i];
        if (ah === 0 && aw === 0) continue;
        for (let n = i * 6, e = n + 6; n < e; n++) {
          const c = Math.cos(kx[n] * x + ky[n] * y + kz[n] * z + phase[n]);
          const ch = c * ah, cw = c * aw;
          hx += px[n] * ch; hy += py[n] * ch; hz += pz[n] * ch;
          wx += px[n] * cw; wy += py[n] * cw; wz += pz[n] * cw;
        }
      }
      const dh = hx * up[0] + hy * up[1] + hz * up[2];
      const dw = wx * up[0] + wy * up[1] + wz * up[2];
      @result = [hx - up[0] * dh + up[0] * dw, hy - up[1] * dh + up[1] * dw, hz - up[2] * dh + up[2] * dw];
    }
  end;
end;

function TGustField.calm: Boolean;
begin
  for var i := 0 to GUST_SHELLS - 1 do
  begin
    var h: Float := ampH[i];
    var w: Float := ampW[i];
    if (h <> 0) or (w <> 0) then
    begin
      result := false;
      exit;
    end;
  end;
  result := true;
end;

function gustProbes(spec: TSpec): TVecArray;
begin
  var outp: TVecArray := [];
  for var i := 0 to PROBES - 1 do outp.Add([0.0, 0.0, 0.0]);
  for var kk := 0 to WING_STATIONS - 1 do
  begin
    var s := spec.wingSect((Float(spec.span) * (kk + 0.5)) / WING_STATIONS);
    var le := TVec(s.le);
    var cdir := TVec(s.cdir);
    var c: Float := s.c;
    var at: TVec := [];
    for var i := 0 to 2 do at.Add(le[i] + cdir[i] * RT(0.25 * c));
    outp[1 + kk] := [-at[0], at[1], at[2]];
    outp[1 + WING_STATIONS + kk] := at;
  end;
  var nose: Float := 0;
  var cs := OrElse(spec.contacts, NewArr);
  for var i := 0 to ArrLen(cs) - 1 do nose := Min(nose, Float(cs[i][0][2]));
  nose := Min(nose, -1);
  var tv: Variant := JNull;
  if Truthy(spec.tail) then tv := spec.tail.finBase;
  var tail: TVec;
  if Truthy(tv) then tail := TVec(tv) else tail := [0.0, 0.0, -nose];
  if tail[2] < 1 then tail := [0.0, 0.0, -nose];
  outp[PROBES - 2] := [0.0, 0.0, nose];
  outp[PROBES - 1] := [0.0, tail[1], tail[2]];
  result := outp;
end;

end.
