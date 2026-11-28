unit sw.math;

// 1:1 port of NativeJS/src/math.js
// Small glam replacement. Vectors are plain arrays [x, y, z], quaternions
// [x, y, z, w] (glam order), 4x4 matrices column-major arrays of 16 numbers
// (same memory layout as glam's Mat4 / WGSL mat4x4f). Every function returns a
// new array; nothing mutates its arguments.
//
// TVec / TQuat / TMat4 are DWScript dynamic arrays, which compile to plain JS
// arrays - so they stay layout-compatible with the original JS code.

interface

uses
  qtx.sysutils;

type
  TVec  = array of Float;
  TQuat = array of Float;
  TMat4 = array of Float;
  TFloatArray = array of Float;
  TIntArray = array of Integer;
  TVecArray = array of TVec;
  TVecArrays = array of TVecArray;

// PI and TAU come from Math.PI at run time: DWS emits folded float constants with
// only 15 digits (3.14159265358979), which would differ from the JS original.
function PI: Float;
function TAU: Float;

// Identity at run time: keeps an expression of literals from being folded by the
// compiler (folded doubles are emitted with 15 digits only). RT(1.0) / 7.0 = JS 1.0 / 7.0.
function RT(x: Float): Float;
function clamp(x, a, b: Float): Float;
function lerp(a, b, t: Float): Float;
function smoothstep(a, b, x: Float): Float;
function deg(r: Float): Float;
function rad(d: Float): Float;
function isFiniteF(x: Float): Boolean;
function hypot4(a, b, c, d: Float): Float;

// ---------------------------------------------------------------- vec3
function v3(x: Float = 0; y: Float = 0; z: Float = 0): TVec;
function V2(a, b: Float): TVec;
function V4(a, b, c, d: Float): TVec;
function V5(a, b, c, d, e: Float): TVec;
function V7(a, b, c, d, e, f, g: Float): TVec;
function VF(const a: array of Float): TVec; // any length
function VV(const a, b: TVec): TVecArray; // [a, b]
function ZERO: TVec;
function AX: TVec;   // X in the JS original (X clashes with nothing, but keep pascal-safe names)
function AY: TVec;
function AZ: TVec;
function add(const a, b: TVec): TVec;
function sub(const a, b: TVec): TVec;
function mul(const a, b: TVec): TVec;
function scale(const a: TVec; s: Float): TVec;
function neg(const a: TVec): TVec;
function addScaled(const a, b: TVec; s: Float): TVec;
function dot(const a, b: TVec): Float;
function cross(const a, b: TVec): TVec;
function lengthSq(const a: TVec): Float;
function vlength(const a: TVec): Float;
function distance(const a, b: TVec): Float;
function normalize(const a: TVec): TVec;
function normalizeOrZero(const a: TVec): TVec;
function vlerp(const a, b: TVec; t: Float): TVec;
function vmin(const a, b: TVec): TVec;
function vmax(const a, b: TVec): TVec;
function vclampLength(const a: TVec; max: Float): TVec;

// ---------------------------------------------------------------- quat [x, y, z, w]
function QI: TQuat;
function qAxisAngle(const axis: TVec; ang: Float): TQuat;
function qScaledAxis(const v: TVec): TQuat;
function qRotX(a: Float): TQuat;
function qRotY(a: Float): TQuat;
function qRotZ(a: Float): TQuat;
function qMul(const a, b: TQuat): TQuat;
function qConj(const q: TQuat): TQuat;
function qNormalize(const q: TQuat): TQuat;
function qRotate(const q: TQuat; const v: TVec): TVec;
function qFromCols(const x, y, z: TVec): TQuat;
function qSlerp(const a: TQuat; b: TQuat; t: Float): TQuat;

// ---------------------------------------------------------------- mat4 (column-major)
function M4I: TMat4;
function m4Mul(const a, b: TMat4): TMat4;
function m4Translation(const t: TVec): TMat4;
function m4Scale(const s: TVec): TMat4;
function m4RotTrans(const q: TQuat): TMat4; overload;
function m4RotTrans(const q: TQuat; const t: TVec): TMat4; overload;
function m4SRT(const s: TVec; const q: TQuat; const t: TVec): TMat4;
function m4Point(const m: TMat4; const p: TVec): TVec;
function m4Vector(const m: TMat4; const v: TVec): TVec;
function m4Invert(const m: TMat4): TMat4;
function m4LookTo(const eye, dir, up: TVec): TMat4;
function m4PerspectiveRev(fovY, aspect, near: Float): TMat4;

implementation

function PI: Float;
begin
  asm @result = Math.PI; end;
end;

function TAU: Float;
begin
  asm @result = 2 * Math.PI; end;
end;

function RT(x: Float): Float;
begin
  result := x;
end;

function clamp(x, a, b: Float): Float;
begin
  if x < a then result := a
  else if x > b then result := b
  else result := x;
end;

function lerp(a, b, t: Float): Float;
begin
  result := a + (b - a) * t;
end;

function smoothstep(a, b, x: Float): Float;
begin
  var t := clamp((x - a) / (b - a), 0, 1);
  result := t * t * (3 - 2 * t);
end;

function deg(r: Float): Float;
begin
  result := (r * 180) / PI;
end;

function rad(d: Float): Float;
begin
  result := (d * PI) / 180;
end;

function isFiniteF(x: Float): Boolean;
begin
  asm @result = Number.isFinite(@x); end;
end;

function hypot4(a, b, c, d: Float): Float;
begin
  asm @result = Math.hypot(@a, @b, @c, @d); end;
end;

// ---------------------------------------------------------------- vec3

function v3(x: Float = 0; y: Float = 0; z: Float = 0): TVec;
begin
  result := [x, y, z];
end;

function V2(a, b: Float): TVec;
begin
  result := [a, b];
end;

function V4(a, b, c, d: Float): TVec;
begin
  result := [a, b, c, d];
end;

function V5(a, b, c, d, e: Float): TVec;
begin
  result := [a, b, c, d, e];
end;

function V7(a, b, c, d, e, f, g: Float): TVec;
begin
  result := [a, b, c, d, e, f, g];
end;

function VF(const a: array of Float): TVec;
begin
  result := [];
  for var x in a do result.Add(x);
end;

function VV(const a, b: TVec): TVecArray;
begin
  result := [a, b];
end;

function ZERO: TVec;
begin
  result := [0.0, 0.0, 0.0];
end;

function AX: TVec;
begin
  result := [1.0, 0.0, 0.0];
end;

function AY: TVec;
begin
  result := [0.0, 1.0, 0.0];
end;

function AZ: TVec;
begin
  result := [0.0, 0.0, 1.0];
end;

function add(const a, b: TVec): TVec;
begin
  result := [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
end;

function sub(const a, b: TVec): TVec;
begin
  result := [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
end;

function mul(const a, b: TVec): TVec;
begin
  result := [a[0] * b[0], a[1] * b[1], a[2] * b[2]];
end;

function scale(const a: TVec; s: Float): TVec;
begin
  result := [a[0] * s, a[1] * s, a[2] * s];
end;

function neg(const a: TVec): TVec;
begin
  result := [-a[0], -a[1], -a[2]];
end;

function addScaled(const a, b: TVec; s: Float): TVec;
begin
  result := [a[0] + b[0] * s, a[1] + b[1] * s, a[2] + b[2] * s];
end;

function dot(const a, b: TVec): Float;
begin
  result := a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
end;

function cross(const a, b: TVec): TVec;
begin
  result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
end;

function lengthSq(const a: TVec): Float;
begin
  result := dot(a, a);
end;

function vlength(const a: TVec): Float;
begin
  result := Sqrt(dot(a, a));
end;

function distance(const a, b: TVec): Float;
begin
  result := vlength(sub(a, b));
end;

function normalize(const a: TVec): TVec;
begin
  var l := vlength(a);
  if l > 0 then result := scale(a, 1 / l)
  else result := [0.0, 0.0, 0.0];
end;

function normalizeOrZero(const a: TVec): TVec;
begin
  var l := vlength(a);
  if (l > 1e-30) and isFiniteF(l) then result := scale(a, 1 / l)
  else result := [0.0, 0.0, 0.0];
end;

function vlerp(const a, b: TVec; t: Float): TVec;
begin
  result := [lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t)];
end;

function vmin(const a, b: TVec): TVec;
begin
  result := [Min(a[0], b[0]), Min(a[1], b[1]), Min(a[2], b[2])];
end;

function vmax(const a, b: TVec): TVec;
begin
  result := [Max(a[0], b[0]), Max(a[1], b[1]), Max(a[2], b[2])];
end;

function vclampLength(const a: TVec; max: Float): TVec;
begin
  var l := vlength(a);
  if l > max then result := scale(a, max / l)
  else result := a;
end;

// ---------------------------------------------------------------- quat

function QI: TQuat;
begin
  result := [0.0, 0.0, 0.0, 1.0];
end;

function qAxisAngle(const axis: TVec; ang: Float): TQuat;
begin
  var s := Sin(ang * 0.5);
  result := [axis[0] * s, axis[1] * s, axis[2] * s, Cos(ang * 0.5)];
end;

function qScaledAxis(const v: TVec): TQuat;
begin
  var l := vlength(v);
  if l < 1e-12 then result := [0.0, 0.0, 0.0, 1.0]
  else result := qAxisAngle(scale(v, 1 / l), l);
end;

function qRotX(a: Float): TQuat;
begin
  result := [Sin(a / 2), 0.0, 0.0, Cos(a / 2)];
end;

function qRotY(a: Float): TQuat;
begin
  result := [0.0, Sin(a / 2), 0.0, Cos(a / 2)];
end;

function qRotZ(a: Float): TQuat;
begin
  result := [0.0, 0.0, Sin(a / 2), Cos(a / 2)];
end;

function qMul(const a, b: TQuat): TQuat;
begin
  result := [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
  ];
end;

function qConj(const q: TQuat): TQuat;
begin
  result := [-q[0], -q[1], -q[2], q[3]];
end;

function qNormalize(const q: TQuat): TQuat;
begin
  var l := hypot4(q[0], q[1], q[2], q[3]);
  result := [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
end;

function qRotate(const q: TQuat; const v: TVec): TVec;
begin
  var u: TVec := [q[0], q[1], q[2]];
  var t := scale(cross(u, v), 2);
  result := add(add(v, scale(t, q[3])), cross(u, t));
end;

function qFromCols(const x, y, z: TVec): TQuat;
begin
  var m00 := x[0]; var m10 := x[1]; var m20 := x[2];
  var m01 := y[0]; var m11 := y[1]; var m21 := y[2];
  var m02 := z[0]; var m12 := z[1]; var m22 := z[2];
  var tr := m00 + m11 + m22;
  var q: TQuat;
  if tr > 0 then
  begin
    var s := Sqrt(tr + 1) * 2;
    q := [(m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s];
  end else
  if (m00 > m11) and (m00 > m22) then
  begin
    var s := Sqrt(1 + m00 - m11 - m22) * 2;
    q := [0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s];
  end else
  if m11 > m22 then
  begin
    var s := Sqrt(1 + m11 - m00 - m22) * 2;
    q := [(m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s];
  end else
  begin
    var s := Sqrt(1 + m22 - m00 - m11) * 2;
    q := [(m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s];
  end;
  result := qNormalize(q);
end;

function qSlerp(const a: TQuat; b: TQuat; t: Float): TQuat;
begin
  var d := a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
  if d < 0 then
  begin
    b := [-b[0], -b[1], -b[2], -b[3]];
    d := -d;
  end;
  if d > 0.9995 then
  begin
    result := qNormalize([lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t), lerp(a[3], b[3], t)]);
    exit;
  end;
  var th := ArcCos(d);
  var s := Sin(th);
  var wa := Sin((1 - t) * th) / s;
  var wb := Sin(t * th) / s;
  result := [a[0] * wa + b[0] * wb, a[1] * wa + b[1] * wb, a[2] * wa + b[2] * wb, a[3] * wa + b[3] * wb];
end;

// ---------------------------------------------------------------- mat4

function M4I: TMat4;
begin
  result := [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0];
end;

function m4Mul(const a, b: TMat4): TMat4;
begin
  result.SetLength(16);
  for var c := 0 to 3 do
    for var r := 0 to 3 do
      result[c * 4 + r] := a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
end;

function m4Translation(const t: TVec): TMat4;
begin
  result := [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, t[0], t[1], t[2], 1.0];
end;

function m4Scale(const s: TVec): TMat4;
begin
  result := [s[0], 0.0, 0.0, 0.0, 0.0, s[1], 0.0, 0.0, 0.0, 0.0, s[2], 0.0, 0.0, 0.0, 0.0, 1.0];
end;

function m4RotTrans(const q: TQuat): TMat4;
begin
  result := m4RotTrans(q, [0.0, 0.0, 0.0]);
end;

function m4RotTrans(const q: TQuat; const t: TVec): TMat4;
begin
  var x := q[0]; var y := q[1]; var z := q[2]; var w := q[3];
  var x2 := x + x; var y2 := y + y; var z2 := z + z;
  var xx := x * x2; var xy := x * y2; var xz := x * z2;
  var yy := y * y2; var yz := y * z2; var zz := z * z2;
  var wx := w * x2; var wy := w * y2; var wz := w * z2;
  result := [1 - (yy + zz), xy + wz, xz - wy, 0.0,
             xy - wz, 1 - (xx + zz), yz + wx, 0.0,
             xz + wy, yz - wx, 1 - (xx + yy), 0.0,
             t[0], t[1], t[2], 1.0];
end;

function m4SRT(const s: TVec; const q: TQuat; const t: TVec): TMat4;
begin
  result := m4RotTrans(q, t);
  for var i := 0 to 2 do
  begin
    result[i] := result[i] * s[0];
    result[4 + i] := result[4 + i] * s[1];
    result[8 + i] := result[8 + i] * s[2];
  end;
end;

function m4Point(const m: TMat4; const p: TVec): TVec;
begin
  result := [
    m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
    m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
    m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14]
  ];
end;

function m4Vector(const m: TMat4; const v: TVec): TVec;
begin
  result := [
    m[0] * v[0] + m[4] * v[1] + m[8] * v[2],
    m[1] * v[0] + m[5] * v[1] + m[9] * v[2],
    m[2] * v[0] + m[6] * v[1] + m[10] * v[2]
  ];
end;

function m4Invert(const m: TMat4): TMat4;
begin
  var a00 := m[0];  var a01 := m[1];  var a02 := m[2];  var a03 := m[3];
  var a10 := m[4];  var a11 := m[5];  var a12 := m[6];  var a13 := m[7];
  var a20 := m[8];  var a21 := m[9];  var a22 := m[10]; var a23 := m[11];
  var a30 := m[12]; var a31 := m[13]; var a32 := m[14]; var a33 := m[15];
  var b00 := a00 * a11 - a01 * a10; var b01 := a00 * a12 - a02 * a10; var b02 := a00 * a13 - a03 * a10;
  var b03 := a01 * a12 - a02 * a11; var b04 := a01 * a13 - a03 * a11; var b05 := a02 * a13 - a03 * a12;
  var b06 := a20 * a31 - a21 * a30; var b07 := a20 * a32 - a22 * a30; var b08 := a20 * a33 - a23 * a30;
  var b09 := a21 * a32 - a22 * a31; var b10 := a21 * a33 - a23 * a31; var b11 := a22 * a33 - a23 * a32;
  var det := b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06;
  var d := 1 / det;
  result := [
    (a11 * b11 - a12 * b10 + a13 * b09) * d, (a02 * b10 - a01 * b11 - a03 * b09) * d, (a31 * b05 - a32 * b04 + a33 * b03) * d, (a22 * b04 - a21 * b05 - a23 * b03) * d,
    (a12 * b08 - a10 * b11 - a13 * b07) * d, (a00 * b11 - a02 * b08 + a03 * b07) * d, (a32 * b02 - a30 * b05 - a33 * b01) * d, (a20 * b05 - a22 * b02 + a23 * b01) * d,
    (a10 * b10 - a11 * b08 + a13 * b06) * d, (a01 * b08 - a00 * b10 - a03 * b06) * d, (a30 * b04 - a31 * b02 + a33 * b00) * d, (a21 * b02 - a20 * b04 - a23 * b00) * d,
    (a11 * b07 - a10 * b09 - a12 * b06) * d, (a00 * b09 - a01 * b07 + a02 * b06) * d, (a31 * b01 - a30 * b03 - a32 * b00) * d, (a20 * b03 - a21 * b01 + a22 * b00) * d
  ];
end;

function m4LookTo(const eye, dir, up: TVec): TMat4;
begin
  var f := normalize(dir);
  var s := normalize(cross(f, up));
  var u := cross(s, f);
  result := [s[0], u[0], -f[0], 0.0,
             s[1], u[1], -f[1], 0.0,
             s[2], u[2], -f[2], 0.0,
             -dot(s, eye), -dot(u, eye), dot(f, eye), 1.0];
end;

function m4PerspectiveRev(fovY, aspect, near: Float): TMat4;
begin
  var f := 1 / Tan(fovY / 2);
  result := [f / aspect, 0.0, 0.0, 0.0, 0.0, f, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, near, 0.0];
end;

end.
