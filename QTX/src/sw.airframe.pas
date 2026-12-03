unit sw.airframe;

// 1:1 port of NativeJS/src/airframe.js (port of src/airframe.rs): the toolkit
// the procedural aircraft are modelled with. Procedural meshes built from
// analytic surfaces (lofted sections, NACA-section lifting surfaces, lathes,
// tubes, extrusions), the pieces a model is made of and how each one moves,
// and the ambient occlusion bake.
//
// Body axes: +X right, +Y up, -Z forward, origin at the CG. Every piece keeps
// its vertices in the body frame at rest.
//
// Vertex layout (Rust `PartVertex`): pos(3) nrm(3) col(4: linear rgb, a = baked
// AO) uv(2) mat(4: material, pattern, wear, extra). While building, a TMesh
// keeps plain JS arrays; `TModel.finish` swaps them for typed arrays in place
// (same field, the JS array and the typed array index alike).
//
// Winding / culling: the meshes are NOT consistently wound; draw them without
// back-face culling, lighting uses the vertex normals.
//
// Port notes: JS `Drive.new` is `TDrive.Make` (new is reserved); pieces, anims,
// inputs and roles are JObject classes (plain JS objects, as in the original).

interface

uses
  qtx.sysutils, sw.js, sw.math;

function FRAC_PI_2: Float;

type
  // Material ids (vertex mat.x); keep in step with plane.wgsl.
  mat = class
  public
    const PAINT = 0; const LIVERY = 1; const ALU = 2; const STEEL = 3; const RUBBER = 4;
    const PLASTIC = 5; const FABRIC = 6; const GLASS = 7; const LAMP = 8; const GAUGE = 9;
    const BLACK = 10; const EXHAUST = 11; const SCREW = 12; const PROP = 13; const DISPLAY = 14;
    const SATIN = 15; const PROPDISC = 16;
  end;

  // Surface patterns (vertex mat.y); keep in step with plane.wgsl.
  pat = class
  public
    const FUSE = 1; const WING = 2; const CTRL = 3; const COWL = 4; const TAIL = 5; const TREAD = 6;
    const LINING = 7; const SEAT = 8; const CARPET = 9; const PANEL = 10; const PLACARD = 11;
    const KNURL = 12; const NACELLE = 13; const LEGEND = 14; const FLEECE = 15; const SPINNER = 16;
    const PIT = 18; const MESH = 19; const WEBBING = 20; const NONSLIP = 21; const STRIPE = 22; const HOSE = 23;
  end;

  // Light ids (vertex mat.w on LAMP); keep in step with plane.wgsl.
  lamp = class
  public
    const NAV_RED = 0; const NAV_GREEN = 1; const TAIL = 2; const STROBE = 3; const BEACON = 4;
    const LANDING = 5; const GEAR_DOWN = 6; const GEAR_UP = 7; const ANNUNC = 8; const FORMATION = 9;
  end;

  TMat = class
  public
    id, pattern: Integer;
    col: TVec;
    extra: Float;
    constructor Create(aid, apattern: Integer; const acol: TVec; aextra: Float);
    // copy with surface pattern `p` (Rust `Mat::pat`)
    function pat(p: Integer): TMat;
    // copy with extra `e` (Rust `Mat::x`)
    function x(e: Float): TMat;
  end;

  // A surface point (Rust `SP`): position, uv, wear.
  TSP = record
    p: TVec;
    uv: TVec;
    wear: Float;
  end;
  TSPRow = array of TSP;
  TSPRows = array of TSPRow;

  TPatchFn = function(u, v: Float): TSP;
  TRadiusFn = function(t: Float): Float;
  TFloatFn = function(s: Float): Float;

  TMesh = class
  public
    pos, nrm, col, uv, mat: TFloatArray;
    idx: TIntArray;
    function count: Integer;
    function push(const p, n, auv: TVec; m: TMat; wear: Float): Integer;
    function pushFrom(o: TMesh; i: Integer): Integer;
    function append(o: TMesh): TMesh;
    function clone: TMesh;
    function getPos(i: Integer): TVec;
    function getNrm(i: Integer): TVec;
    function transform(from: Integer; const t: TMat4): TMesh;
    function mirrorX: TMesh;
    procedure grid(m: TMat; const rows: TSPRows; wrap, flip: Boolean);
    procedure patch(m: TMat; nu, nv: Integer; flip: Boolean; f: TPatchFn);
    procedure quad(m: TMat; const p: TVecArray);
    procedure fan(m: TMat; const c: TVec; const ring: TVecArray; const n: TVec);
    procedure rbox(m: TMat; const c, h: TVec; r: Float; const rot: TQuat);
    procedure lathe(m: TMat; const c, axis: TVec; const prof: TVecArray; segs: Integer; smooth: Boolean);
    procedure tube(m: TMat; const pts: TVecArray; r: TRadiusFn; segs: Integer; caps: Boolean);
    procedure slab(m: TMat; const outline: TVecArray; const holes: TVecArrays; const o, ax, ay: TVec; depth: Float);
    procedure disc(m: TMat; const c: TVec; n: TVec; const up: TVec; r: Float; segs: Integer);
    procedure dome(m: TMat; const c: TVec; n: TVec; r, h: Float; segs: Integer; spin: Float);
    procedure screw(m: TMat; const c, n: TVec; r, seed: Float);
    procedure bolt(m: TMat; const c: TVec; n: TVec; r: Float);
    // Typed-array form for the renderer: { pos, nrm, col, uv, mat: Float32Array, idx: Uint32Array }
    function toTyped: Variant;
    // swap the JS arrays for typed arrays in place (Model.finish)
    procedure makeTyped;
  end;

  TTriangulation = record
    pts: TVecArray;
    tris: TIntArray;
  end;

  // A lifting surface's section: { le, c, cdir, up, tf } (plain JS object).
  TSect = class(JObject)
    le: TVec;
    c: Float;
    cdir: TVec;
    up: TVec;
    tf: Float;
  end;

  TSectFn = function(s: Float): TSect;

  TFoil = class
  public
    at: TSectFn;
    t, camber: Float;
    constructor Create(aat: TSectFn; at_: Float; acamber: Float);
    // Point on the surface; nose >= 0 rounds the section off to start at that chord fraction.
    function pt(s, xc, side, nose: Float): TVec;
    function ptK(k: TSect; xc, side, nose: Float): TVec;
    // The skin between chord fractions x0(s) and x1(s), upper surface then lower.
    procedure skin(mesh: TMesh; m: TMat; s0, s1: Float; ns: Integer; x0, x1: TFloatFn; nx: Integer; nose: Boolean);
    // The flat web closing an open skin at chord fraction x(s).
    procedure web(mesh: TMesh; m: TMat; s0, s1: Float; ns: Integer; x: TFloatFn);
    // Flat end cap of the section at s between chord fractions a and b.
    procedure cap(mesh: TMesh; m: TMat; s, a, b: Float; nose: Boolean);
  end;

  // What moves a piece (Rust `Input`): { id, arg }.
  TInput = class(JObject)
    id: String;
    arg: Variant;
  end;

  Input = class
  public
    class function mk(const aid: String): TInput; overload; static;
    class function mk(const aid: String; aarg: Integer): TInput; overload; static;
    class function Aileron(side: Integer): TInput; static; // -1 left, +1 right: +1 trailing edge down
    class function Elevator: TInput; static;
    class function Rudder: TInput; static;
    class function Pitch: TInput; static;
    class function Roll: TInput; static;
    class function Yaw: TInput; static;
    class function Flaps: TInput; static;
    class function FlapLever: TInput; static;
    class function Slats: TInput; static;
    class function Spoiler(side: Integer): TInput; static;
    class function Gear: TInput; static;
    class function GearHandle: TInput; static;
    class function Compress(k: Integer): TInput; static;
    class function Wheel(k: Integer): TInput; static;
    class function Steer: TInput; static;
    class function Prop: TInput; static;
    class function Throttle: TInput; static;
    class function Trim: TInput; static;
    class function Master: TInput; static;
    class function Ignition: TInput; static;
    class function FuelControl(k: Integer): TInput; static;
    class function Battery(k: Integer): TInput; static;
    class function Mixture: TInput; static;
    class function ParkingBrake: TInput; static;
    class function Brake(side: Integer): TInput; static;
    class function LandingLights: TInput; static;
    class function FuelValve: TInput; static;
    class function PropControl: TInput; static;
    class function CowlFlaps: TInput; static;
    class function Reverser: TInput; static;
    class function Mach: TInput; static;
    class function Canopy: TInput; static;
    class function Speedbrake: TInput; static;
    // the A350's EFIS range selector's detent (plane.ndRange, 0 ZOOM .. 7 640 NM)
    class function NdRange: TInput; static;
  end;

  // curve: { kind: 'lin' } | { kind: 'smooth', a, b } | { kind: 'pulse', a, b, c, d }
  TCurve = class(JObject)
    kind: String;
    a, b, c, d: Float;
  end;

  // `offset + gain * curve(input)`: radians for a hinge, metres for a slide.
  TDrive = class
  public
    input: TInput;
    gain: Float;
    curve: TCurve;
    offset_: Float;
    constructor Create(ainput: TInput; again: Float; acurve: TCurve = nil; aoffset: Float = 0);
    class function Make(ainput: TInput; again: Float): TDrive; static;   // JS Drive.new
    class function NONE: TDrive; static;
    function smooth(a, b: Float): TDrive;
    function pulse(a, b, c, d: Float): TDrive;
    function offset(o: Float): TDrive;
    // The drive's value for an input value x.
    function eval(x: Float): Float;
  end;

  // How a piece moves (Rust `Anim`):
  // { kind: 'fixed' } | { kind: 'move', turn: [Drive, Drive], slide: Drive, dir }
  // | { kind: 'noseLeg' } | { kind: 'linkUpper' } | { kind: 'linkLower' } | { kind: 'mainLeg', side }
  TAnim = class(JObject)
    kind: String;
    turn: array of TDrive;
    slide: TDrive;
    dir: TVec;
    side: Integer;
  end;

  TAnimFn = function(side: Integer): TAnim;

  Anim = class
  public
    class function Fixed: TAnim; static;
    class function NoseLeg: TAnim; static;
    class function LinkUpper: TAnim; static;
    class function LinkLower: TAnim; static;
    class function MainLeg(side: Integer): TAnim; static;
    // turns about the hinge by d
    class function hinge(d: TDrive): TAnim; static;
    class function hinge2(a, b: TDrive): TAnim; static;
    // slides along dir by d metres
    class function slide(d: TDrive; const dir: TVec): TAnim; static;
    class function turnSlide(t, s: TDrive; const dir: TVec): TAnim; static;
  end;

  // What a piece is to the damage model (Rust `Role`): { id, arg }.
  TRole = class(JObject)
    id: String;
    arg: Variant;
  end;

  Role = class
  public
    class function Other: TRole; static;
    class function Aileron(side: Integer): TRole; static; // 0 left, 1 right
    class function Flap(side: Integer): TRole; static;
    class function Elevator: TRole; static;
    class function Rudder: TRole; static;
    class function Stab: TRole; static;
    class function Prop: TRole; static;
    class function WingStructure(side: Integer): TRole; static;
    class function TailStructure: TRole; static;
    class function TailCone: TRole; static;
    class function Gear(leg: Integer): TRole; static;
  end;

  // A piece of a model (plain JS object as in the original). parent: index or -1.
  TPiece = class(JObject)
    name: String;
    mesh: TMesh;
    group: Integer;
    parent: Integer;
    pivot: TVec;
    axis: TVec;
    anim: TAnim;
    role: TRole;
    vis: String;
    glass: Boolean;
    occluder: Boolean;
    hotspot: Variant;  // a cockpit mouse target (cockpit), offset from the pivot
    cut: Boolean;
  end;
  TPieceArray = array of TPiece;

  TPairIdx = record
    l, r: Integer;
  end;

  TBuilder = class
  public
    pieces: TPieceArray;
    function add(const name: String; group: Integer; mesh: TMesh; anim: TAnim; const pivot, axis: TVec; parent: Integer = -1): Integer;
    function fixed(const name: String; group: Integer; mesh: TMesh): Integer;
    // Add a right-side piece and its mirror image on the left. Returns [left, right].
    function pair(const name: array of String; const group: array of Integer; mesh: TMesh; anim: TAnimFn; const pivot, axis: TVec): TPairIdx; overload;
    function pair(const name: array of String; const group: array of Integer; mesh: TMesh; anim: TAnimFn; const pivot, axis: TVec; const parent: array of Integer): TPairIdx; overload;
    function role(i: Integer; r: TRole): TBuilder;
  end;

  TLampAt = record
    piece: Integer;
    at: TVec;
    id: Integer;
  end;
  TLampArray = array of TLampAt;

  // A finished model: pieces with typed-array meshes.
  TModel = class
  public
    pieces: TPieceArray;
    groups: Variant;
    constructor Create(const apieces: TPieceArray);
    class function finish(pieces: TPieceArray): TModel; static;
    function lamps: TLampArray;
    // Centre and half size of everything solid in it (body frame, at rest): [centre, half].
    function bounds: TVecArray;
  end;

  // AO bake config: { vox, reach, rays, open(q, pattern), smooth (default on), progress(f) }
  TAoOpenFn = function(const q: TVec; pattern: Float): Boolean;
  TAoProgressFn = procedure(f: Float);
  TAoCfg = record
    vox, reach: Float;
    rays: Integer;
    open: TAoOpenFn;
    noSmooth: Boolean;   // JS `smooth: false`
    progress: TAoProgressFn;
  end;

// fgmodel.rs P_TEX (a downloaded model's textured surface): also cut by the openings.
const
  P_TEX = 24;

  // When a piece is drawn.
  Vis_Always = 'Always';
  Vis_SlowProp = 'SlowProp';
  Vis_FastProp = 'FastProp';
  Vis_Chute = 'Chute';

  // The breakable groups (names and masses in `Spec::groups`).
  N_GROUPS = 7;
  G_FUSE = 0;
  G_TAIL = 1;
  G_LWING = 2;
  G_RWING = 3;
  G_ENGINE = 4;
  G_PROP = 5;
  G_GEAR = 6;

// Common finishes (linear colour); functions (cached), as unit initialization is not smart-linked.
function WHITE: TMat;
function PAINT_WHITE: TMat;
function ALU: TMat;
function STEEL: TMat;
function CHROME: TMat;
function RUBBER: TMat;
function BLACK: TMat;
function PRIMER: TMat;
function GREY: TMat;
function SCREW_STEEL: TMat;
function SCREW_PAINT: TMat;
function SCREW_BLACK: TMat;

function mt(id: Integer; r, g, b: Float): TMat;
function SP(const p: TVec; u, v, wear: Float): TSP; overload;
function SP(const p, uv: TVec; wear: Float): TSP; overload;

// glam helpers
function anyOrtho(const v: TVec): TVec;
function qArc(const from, &to: TVec): TQuat;
function m4AxisAngle(const axis: TVec; a: Float): TMat4;
function m4Hinge(const p, axis: TVec; a: Float): TMat4;
function hash(x: Float): Float;

// One GPU vertex buffer: 16 floats per vertex, pos(3) nrm(3) col(4) uv(2) mat(4).
function interleave(mesh: TMesh): Variant; overload;
function interleave(pos, nrm, col, uv, mt_: Variant): Variant; overload;

function triangulate(const outline: TVecArray): TTriangulation; overload;
function triangulate(const outline: TVecArray; const holes: TVecArrays): TTriangulation; overload;

// NACA four-digit section: [camber line height, half thickness] at chord fraction x.
function naca(x, t, m: Float): TVec;
function sect(const le: TVec; c: Float; const cdir, up: TVec; tf: Float = 1): TSect;

// Exact signed distance to a polygon (negative inside); p and v are [x, y].
function sdPoly(const p: TVec; const v: TVecArray): Float;
// Does this surface pattern have the openings (windows, gear wells) cut out of it?
function cutBy(pattern: Float): Boolean;
// Only the skin has the gear wells cut in it.
function wellCutBy(pattern: Float): Boolean;

function inputEq(a, b: TInput): Boolean;
// Whether any of the anim's drives follows input i.
function animUses(anim: TAnim; i: TInput): Boolean;
function isStructure(r: TRole): Boolean;

procedure splitCut(var pieces: TPieceArray);

// shared parts
procedure inspectionPlate(m: TMesh; const c, n, up: TVec; r: Float; screws: Integer);
procedure structure(f: TFoil; m: TMesh; s0, s1: Float; const spars: TFloatArray; const ribs: TVecArray);
procedure wheel(m: TMesh; const c, axis: TVec; r, halfW, rim: Float; brake: Boolean);

// Bakes ambient occlusion into every vertex's col.a (building meshes).
procedure bakeAo(const pieces: TPieceArray; const cfg: TAoCfg);

implementation

function FRAC_PI_2: Float;
begin
  result := PI / 2;
end;

//#############################################################################
// materials
//#############################################################################

constructor TMat.Create(aid, apattern: Integer; const acol: TVec; aextra: Float);
begin
  id := aid; pattern := apattern; col := acol; extra := aextra;
end;

function TMat.pat(p: Integer): TMat;
begin
  result := TMat.Create(id, p, col, extra);
end;

function TMat.x(e: Float): TMat;
begin
  result := TMat.Create(id, pattern, col, e);
end;

function mt(id: Integer; r, g, b: Float): TMat;
begin
  result := TMat.Create(id, 0, [r, g, b], 0);
end;

var
  FMats: array of TMat;

function WHITE: TMat;
begin
  if FMats.Length <= 0 then FMats.SetLength(12);
  if FMats[0] = nil then FMats[0] := mt(mat.LIVERY, 0.8, 0.8, 0.78);
  result := FMats[0];
end;

function PAINT_WHITE: TMat;
begin
  if FMats.Length <= 1 then FMats.SetLength(12);
  if FMats[1] = nil then FMats[1] := mt(mat.PAINT, 0.8, 0.8, 0.78);
  result := FMats[1];
end;

function ALU: TMat;
begin
  if FMats.Length <= 2 then FMats.SetLength(12);
  if FMats[2] = nil then FMats[2] := mt(mat.ALU, 0.62, 0.63, 0.65);
  result := FMats[2];
end;

function STEEL: TMat;
begin
  if FMats.Length <= 3 then FMats.SetLength(12);
  if FMats[3] = nil then FMats[3] := mt(mat.STEEL, 0.55, 0.56, 0.58);
  result := FMats[3];
end;

function CHROME: TMat;
begin
  if FMats.Length <= 4 then FMats.SetLength(12);
  if FMats[4] = nil then FMats[4] := mt(mat.STEEL, 0.85, 0.86, 0.88).x(1);
  result := FMats[4];
end;

function RUBBER: TMat;
begin
  if FMats.Length <= 5 then FMats.SetLength(12);
  if FMats[5] = nil then FMats[5] := mt(mat.RUBBER, 0.018, 0.018, 0.02);
  result := FMats[5];
end;

function BLACK: TMat;
begin
  if FMats.Length <= 6 then FMats.SetLength(12);
  if FMats[6] = nil then FMats[6] := mt(mat.BLACK, 0.025, 0.025, 0.027);
  result := FMats[6];
end;

function PRIMER: TMat;
begin
  if FMats.Length <= 7 then FMats.SetLength(12);
  if FMats[7] = nil then FMats[7] := mt(mat.SATIN, 0.2, 0.23, 0.19);
  result := FMats[7];
end;

function GREY: TMat;
begin
  if FMats.Length <= 8 then FMats.SetLength(12);
  if FMats[8] = nil then FMats[8] := mt(mat.SATIN, 0.18, 0.18, 0.18);
  result := FMats[8];
end;

function SCREW_STEEL: TMat;
begin
  if FMats.Length <= 9 then FMats.SetLength(12);
  if FMats[9] = nil then FMats[9] := mt(mat.SCREW, 0.55, 0.56, 0.58);
  result := FMats[9];
end;

function SCREW_PAINT: TMat;
begin
  if FMats.Length <= 10 then FMats.SetLength(12);
  if FMats[10] = nil then FMats[10] := mt(mat.SCREW, 0.78, 0.78, 0.76).x(1);
  result := FMats[10];
end;

function SCREW_BLACK: TMat;
begin
  if FMats.Length <= 11 then FMats.SetLength(12);
  if FMats[11] = nil then FMats[11] := mt(mat.SCREW, 0.03, 0.03, 0.03).x(2);
  result := FMats[11];
end;

function SP(const p: TVec; u, v, wear: Float): TSP;
begin
  result.p := p;
  result.uv := [u, v];
  result.wear := wear;
end;

function SP(const p, uv: TVec; wear: Float): TSP;
begin
  result.p := p;
  result.uv := uv;
  result.wear := wear;
end;

//#############################################################################
// glam helpers
//#############################################################################

// glam f32::signum (+0 -> 1, -0 -> -1)
function signum(v: Float): Float;
begin
  asm @result = (@v > 0 || Object.is(@v, 0) ? 1 : @v < 0 || Object.is(@v, -0) ? -1 : NaN); end;
end;

function anyOrtho(const v: TVec): TVec;
begin
  var s := signum(v[2]);
  var a := -1 / (s + v[2]);
  var b := v[0] * v[1] * a;
  result := [b, s + v[1] * v[1] * a, -v[1]];
end;

function qArc(const from, &to: TVec): TQuat;
begin
  var ome := 1 - 2 * 1.1920929e-7;
  var d := dot(from, &to);
  if d > ome then exit([0.0, 0.0, 0.0, 1.0]);
  if d < -ome then exit(qAxisAngle(anyOrtho(from), PI));
  var c := cross(from, &to);
  result := qNormalize([c[0], c[1], c[2], 1 + d]);
end;

function m4AxisAngle(const axis: TVec; a: Float): TMat4;
begin
  result := m4RotTrans(qAxisAngle(axis, a), [0.0, 0.0, 0.0]);
end;

function m4Hinge(const p, axis: TVec; a: Float): TMat4;
begin
  result := m4Mul(m4Translation(p), m4Mul(m4AxisAngle(axis, a), m4Translation([-p[0], -p[1], -p[2]])));
end;

function minEl(const v: TVec): Float;
begin
  result := Min(v[0], Min(v[1], v[2]));
end;

function v2len(x, y: Float): Float;
begin
  result := Hypot2(x, y);
end;

function v2norm(x, y: Float): TVec;
begin
  var l := Hypot2(x, y);
  if (l > 1e-30) and IsFiniteJS(l) then result := [x / l, y / l]
  else result := [0.0, 0.0];
end;

function hash(x: Float): Float;
begin
  var v := Sin(x * 127.1 + 311.7) * 43758.547;
  result := Abs(v - MathTrunc(v));
end;

//#############################################################################
// TMesh
//#############################################################################

function TMesh.count: Integer;
begin
  result := pos.Length div 3;
end;

function TMesh.push(const p, n, auv: TVec; m: TMat; wear: Float): Integer;
begin
  var l := Hypot3(n[0], n[1], n[2]);
  var k: Float := 0;
  if (l > 1e-30) and IsFiniteJS(l) then k := 1 / l;
  pos.Add(p[0]); pos.Add(p[1]); pos.Add(p[2]);
  nrm.Add(n[0] * k); nrm.Add(n[1] * k); nrm.Add(n[2] * k);
  col.Add(m.col[0]); col.Add(m.col[1]); col.Add(m.col[2]); col.Add(1);
  uv.Add(auv[0]); uv.Add(auv[1]);
  mat.Add(m.id); mat.Add(m.pattern); mat.Add(wear); mat.Add(m.extra);
  result := count - 1;
end;

function TMesh.pushFrom(o: TMesh; i: Integer): Integer;
begin
  pos.Add(o.pos[i * 3]); pos.Add(o.pos[i * 3 + 1]); pos.Add(o.pos[i * 3 + 2]);
  nrm.Add(o.nrm[i * 3]); nrm.Add(o.nrm[i * 3 + 1]); nrm.Add(o.nrm[i * 3 + 2]);
  col.Add(o.col[i * 4]); col.Add(o.col[i * 4 + 1]); col.Add(o.col[i * 4 + 2]); col.Add(o.col[i * 4 + 3]);
  uv.Add(o.uv[i * 2]); uv.Add(o.uv[i * 2 + 1]);
  mat.Add(o.mat[i * 4]); mat.Add(o.mat[i * 4 + 1]); mat.Add(o.mat[i * 4 + 2]); mat.Add(o.mat[i * 4 + 3]);
  result := count - 1;
end;

function TMesh.append(o: TMesh): TMesh;
begin
  var b := count;
  for var i := 0 to o.pos.Length - 1 do pos.Add(o.pos[i]);
  for var i := 0 to o.nrm.Length - 1 do nrm.Add(o.nrm[i]);
  for var i := 0 to o.col.Length - 1 do col.Add(o.col[i]);
  for var i := 0 to o.uv.Length - 1 do uv.Add(o.uv[i]);
  for var i := 0 to o.mat.Length - 1 do mat.Add(o.mat[i]);
  for var i := 0 to o.idx.Length - 1 do idx.Add(o.idx[i] + b);
  result := self;
end;

function TMesh.clone: TMesh;
begin
  var m := TMesh.Create;
  m.pos := pos.Copy(0, pos.Length);
  m.nrm := nrm.Copy(0, nrm.Length);
  m.col := col.Copy(0, col.Length);
  m.uv := uv.Copy(0, uv.Length);
  m.mat := mat.Copy(0, mat.Length);
  m.idx := idx.Copy(0, idx.Length);
  result := m;
end;

function TMesh.getPos(i: Integer): TVec;
begin
  result := [pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]];
end;

function TMesh.getNrm(i: Integer): TVec;
begin
  result := [nrm[i * 3], nrm[i * 3 + 1], nrm[i * 3 + 2]];
end;

function TMesh.transform(from: Integer; const t: TMat4): TMesh;
begin
  for var i := from to count - 1 do
  begin
    var p := m4Point(t, getPos(i));
    var n := normalizeOrZero(m4Vector(t, getNrm(i)));
    pos[i * 3] := p[0]; pos[i * 3 + 1] := p[1]; pos[i * 3 + 2] := p[2];
    nrm[i * 3] := n[0]; nrm[i * 3 + 1] := n[1]; nrm[i * 3 + 2] := n[2];
  end;
  result := self;
end;

function TMesh.mirrorX: TMesh;
begin
  var m := clone;
  var i := 0;
  while i < m.pos.Length do
  begin
    m.pos[i] := -m.pos[i];
    m.nrm[i] := -m.nrm[i];
    i := i + 3;
  end;
  result := m;
end;

procedure TMesh.grid(m: TMat; const rows: TSPRows; wrap, flip: Boolean);

  function p(i, j: Integer): TVec;
  begin
    result := rows[i][j].p;
  end;

  function nAt(b, a, i2, d, c, j: Integer): TVec;
  begin
    result := cross(sub(p(b, j), p(a, j)), sub(p(i2, d), p(i2, c)));
  end;

begin
  var nr := rows.Length;
  if nr < 2 then exit;
  var nc := rows[0].Length;
  if nc < 2 then exit;
  var base := count;
  for var i := 0 to nr - 1 do
    for var j := 0 to nc - 1 do
    begin
      var a := Max(i - 1, 0); var b := Min(i + 1, nr - 1);
      var c, d: Integer;
      if wrap then
      begin
        c := (j + nc - 2) mod (nc - 1);
        d := (j + 1) mod (nc - 1);
      end else
      begin
        c := Max(j - 1, 0);
        d := Min(j + 1, nc - 1);
      end;
      var n := nAt(b, a, i, d, c, j);
      // Degenerate (a pole or a collapsed row): borrow from the neighbours.
      var k := 1;
      while (lengthSq(n) < 1e-14) and (k < 4) do
      begin
        var i2: Integer;
        if i + k < nr then i2 := i + k else i2 := Max(i - k, 0);
        var a2 := Max(i2 - 1, 0); var b2 := Min(i2 + 1, nr - 1);
        n := nAt(b2, a2, i2, d, c, j);
        if lengthSq(n) < 1e-14 then n := nAt(b, a, i2, d, c, j);
        Inc(k);
      end;
      if flip then n := [-n[0], -n[1], -n[2]];
      var r := rows[i][j];
      push(r.p, n, r.uv, m, r.wear);
    end;
  for var i := 0 to nr - 2 do
    for var j := 0 to nc - 2 do
    begin
      var a := base + i * nc + j;
      var b := a + nc;
      idx.Add(a); idx.Add(b); idx.Add(a + 1); idx.Add(a + 1); idx.Add(b); idx.Add(b + 1);
    end;
end;

procedure TMesh.patch(m: TMat; nu, nv: Integer; flip: Boolean; f: TPatchFn);
begin
  var rows: TSPRows;
  for var i := 0 to nu do
  begin
    var row: TSPRow := [];
    for var j := 0 to nv do row.Add(f(i / nu, j / nv));
    rows.Add(row);
  end;
  grid(m, rows, false, flip);
end;

procedure TMesh.quad(m: TMat; const p: TVecArray);
begin
  var n := normalizeOrZero(cross(sub(p[1], p[0]), sub(p[2], p[0])));
  var l01 := vlength(sub(p[1], p[0]));
  var uvs: TVecArray := [V2(0, 0), V2(l01, 0), V2(l01, vlength(sub(p[2], p[1]))), V2(0, vlength(sub(p[3], p[0])))];
  var b := count;
  for var k := 0 to 3 do push(p[k], n, uvs[k], m, 0);
  idx.Add(b); idx.Add(b + 1); idx.Add(b + 2); idx.Add(b); idx.Add(b + 2); idx.Add(b + 3);
end;

// Flat fan from a centre point to a closed ring.
procedure TMesh.fan(m: TMat; const c: TVec; const ring: TVecArray; const n: TVec);
begin
  var b := push(c, n, [0.0, 0.0], m, 0);
  for var k := 0 to ring.Length - 1 do
  begin
    var p := ring[k];
    var d := sub(p, c);
    push(p, n, [d[0] + d[2], d[1]], m, 0);
    if k > 0 then
    begin
      idx.Add(b); idx.Add(b + k); idx.Add(b + k + 1);
    end;
  end;
  var k := ring.Length;
  idx.Add(b); idx.Add(b + k); idx.Add(b + 1);
end;

// Box with rounded edges, `h` half extents, `r` edge radius, rotation quat `rot`.
procedure TMesh.rbox(m: TMat; const c, h: TVec; r: Float; const rot: TQuat);
var
  rr: Float;

  function steps(hh: Float): TFloatArray;
  begin
    var v: TFloatArray := [];
    if rr > 0 then
      for var i := 0 to 3 do v.Add(-hh + rr * (1 - Cos((i / 3) * FRAC_PI_2)))
    else
      v.Add(-hh);
    var w: TFloatArray := [];
    for var i := v.Length - 1 downto 0 do w.Add(-v[i]);
    if Abs(w[0] - v[v.Length - 1]) < 1e-5 then w.Delete(0);
    result := v;
    for var x in w do result.Add(x);
  end;

begin
  var start := count;
  rr := Max(Min(r, minEl(h) * 0.999), 0);
  var lim: TVec := [h[0] - rr, h[1] - rr, h[2] - rr];
  for var a := 0 to 2 do
    for var s in [-1.0, 1.0] do
    begin
      var b := (a + 1) mod 3; var cc := (a + 2) mod 3;
      var sb := steps(h[b]); var sc := steps(h[cc]);
      var base := count;
      var nc := sc.Length;
      for var x in sb do
        for var y in sc do
        begin
          var q: TVec := [0.0, 0.0, 0.0];
          q[a] := s * h[a];
          q[b] := x;
          q[cc] := y;
          var inner: TVec := [Min(Max(q[0], -lim[0]), lim[0]), Min(Max(q[1], -lim[1]), lim[1]), Min(Max(q[2], -lim[2]), lim[2])];
          var d := sub(q, inner);
          var n: TVec;
          if lengthSq(d) > 1e-12 then n := normalize(d)
          else
          begin
            n := [0.0, 0.0, 0.0];
            n[a] := s;
          end;
          push(add(inner, scale(n, rr)), n, [x, y], m, 0);
        end;
      for var i := 0 to sb.Length - 2 do
        for var j := 0 to nc - 2 do
        begin
          var a0 := base + i * nc + j;
          idx.Add(a0); idx.Add(a0 + nc); idx.Add(a0 + 1); idx.Add(a0 + 1); idx.Add(a0 + nc); idx.Add(a0 + nc + 1);
        end;
    end;
  transform(start, m4RotTrans(rot, c));
end;

type
  TLatheRing = record
    r, hgt: Float;
    n: TVec;
    arc: Float;
  end;

function latheRing(r, hgt: Float; const n: TVec; arc: Float): TLatheRing;
begin
  result.r := r; result.hgt := hgt; result.n := n; result.arc := arc;
end;

// Surface of revolution. `prof` is [radius, height] going up the outside;
// `smooth` shares normals between profile segments.
procedure TMesh.lathe(m: TMat; const c, axis: TVec; const prof: TVecArray; segs: Integer; smooth: Boolean);
begin
  var ax := normalize(axis);
  var u := anyOrtho(ax);
  var w := cross(ax, u);
  var sn: TVecArray := [];
  for var k := 0 to prof.Length - 2 do
    sn.Add(v2norm(prof[k + 1][1] - prof[k][1], -(prof[k + 1][0] - prof[k][0])));
  var rings: array of TLatheRing;
  var arc: Float := 0;
  for var k := 0 to prof.Length - 1 do
  begin
    var p := prof[k];
    if k > 0 then arc := arc + v2len(p[0] - prof[k - 1][0], p[1] - prof[k - 1][1]);
    if smooth then
    begin
      var a: TVec := [0.0, 0.0]; var b: TVec := [0.0, 0.0];
      if k > 0 then a := sn[k - 1];
      if k < sn.Length then b := sn[k];
      rings.Add(latheRing(p[0], p[1], v2norm(a[0] + b[0], a[1] + b[1]), arc));
    end else
    begin
      if k > 0 then rings.Add(latheRing(p[0], p[1], sn[k - 1], arc));
      if k + 1 < prof.Length then rings.Add(latheRing(p[0], p[1], sn[k], arc));
    end;
  end;
  var base := count;
  var nc := segs + 1;
  for var rg in rings do
    for var k := 0 to segs do
    begin
      var t := (k / segs) * TAU;
      var ct := Cos(t); var st := Sin(t);
      var d: TVec := [u[0] * ct + w[0] * st, u[1] * ct + w[1] * st, u[2] * ct + w[2] * st];
      var r := rg.r; var hgt := rg.hgt; var n := rg.n;
      var ps: TVec := [c[0] + ax[0] * hgt + d[0] * r, c[1] + ax[1] * hgt + d[1] * r, c[2] + ax[2] * hgt + d[2] * r];
      var nn: TVec := [d[0] * n[0] + ax[0] * n[1], d[1] * n[0] + ax[1] * n[1], d[2] * n[0] + ax[2] * n[1]];
      push(ps, nn, [t * Max(r, 0.004), rg.arc], m, 0);
    end;
  var pairs: TIntArray := [];
  if smooth then
    for var i := 0 to rings.Length - 2 do pairs.Add(i)
  else
    for var k := 0 to (rings.Length div 2) - 1 do pairs.Add(k * 2);
  for var i in pairs do
    for var j := 0 to nc - 2 do
    begin
      var a := base + i * nc + j;
      idx.Add(a); idx.Add(a + nc); idx.Add(a + 1); idx.Add(a + 1); idx.Add(a + nc); idx.Add(a + nc + 1);
    end;
end;

// Tube along a polyline with radius r(t), t in [0, 1] along its length.
procedure TMesh.tube(m: TMat; const pts: TVecArray; r: TRadiusFn; segs: Integer; caps: Boolean);
begin
  var n := pts.Length;
  var tang: TVecArray := [];
  for var i := 0 to n - 1 do tang.Add(normalize(sub(pts[Min(i + 1, n - 1)], pts[Max(i - 1, 0)])));
  var len: TFloatArray := [];
  len.SetLength(n);
  for var i := 0 to n - 1 do len[i] := 0;
  for var i := 1 to n - 1 do len[i] := len[i - 1] + vlength(sub(pts[i], pts[i - 1]));
  var total := Max(len[n - 1], 1e-6);
  var nrmv := anyOrtho(tang[0]);
  var rows: TSPRows := [];
  for var i := 0 to n - 1 do
  begin
    if i > 0 then nrmv := normalize(qRotate(qArc(tang[i - 1], tang[i]), nrmv));
    var b := cross(tang[i], nrmv);
    var rad := r(len[i] / total);
    var row: TSPRow := [];
    for var k := 0 to segs do
    begin
      var a := (k / segs) * TAU;
      var ca := Cos(a); var sa := Sin(a);
      row.Add(SP([pts[i][0] + (nrmv[0] * ca + b[0] * sa) * rad, pts[i][1] + (nrmv[1] * ca + b[1] * sa) * rad, pts[i][2] + (nrmv[2] * ca + b[2] * sa) * rad],
                 a * rad, len[i], 0));
    end;
    rows.Add(row);
  end;
  grid(m, rows, true, true);
  if caps then
    for var e := 0 to 1 do
    begin
      var i: Integer; var d: Float;
      if e = 0 then begin i := 0; d := -1; end else begin i := n - 1; d := 1; end;
      var ring: TVecArray := [];
      for var k := 0 to segs - 1 do ring.Add(rows[i][k].p);
      fan(m, pts[i], ring, scale(tang[i], d));
    end;
end;

// Flat outline (array of [x, y]) with holes, extruded by `depth` behind the plane of ax, ay.
procedure TMesh.slab(m: TMat; const outline: TVecArray; const holes: TVecArrays; const o, ax, ay: TVec; depth: Float);
begin
  var az := normalize(cross(ax, ay));
  var rings: TVecArrays := [outline];
  for var h in holes do rings.Add(h);
  var tr := triangulate(outline, holes);
  for var e := 0 to 1 do
  begin
    var off: Float; var n: TVec;
    if e = 0 then begin off := 0; n := az; end else begin off := -depth; n := scale(az, -1); end;
    if (depth = 0) and (off <> 0) then break;
    var b := count;
    for var p in tr.pts do
      push(add(add(add(o, scale(ax, p[0])), scale(ay, p[1])), scale(az, off)), n, [p[0], p[1]], m, 0);
    for var t in tr.tris do idx.Add(b + t);
  end;
  if depth > 0 then
    for var ring in rings do
      for var k := 0 to ring.Length - 1 do
      begin
        var p := ring[k]; var q := ring[(k + 1) mod ring.Length];
        var a := add(add(o, scale(ax, p[0])), scale(ay, p[1]));
        var b := add(add(o, scale(ax, q[0])), scale(ay, q[1]));
        quad(m, [a, b, sub(b, scale(az, depth)), sub(a, scale(az, depth))]);
      end;
end;

// Disc facing `n`, with uv the local frame scaled to [-1, 1].
procedure TMesh.disc(m: TMat; const c: TVec; n: TVec; const up: TVec; r: Float; segs: Integer);
begin
  n := normalize(n);
  var y := normalize(sub(up, scale(n, dot(up, n))));
  var x := cross(y, n);
  var b := push(c, n, [0.0, 0.0], m, 0);
  for var k := 0 to segs do
  begin
    var a := (k / segs) * TAU;
    var ca := Cos(a); var sa := Sin(a);
    push(add(c, scale(add(scale(x, ca), scale(y, sa)), r)), n, [ca, sa], m, 0);
    if k > 0 then
    begin
      idx.Add(b); idx.Add(b + k); idx.Add(b + k + 1);
    end;
  end;
end;

// Low domed head (screw, rivet, knob) of radius r, height h; uv is a local frame turned by `spin`.
procedure TMesh.dome(m: TMat; const c: TVec; n: TVec; r, h: Float; segs: Integer; spin: Float);
begin
  n := normalize(n);
  var x0 := anyOrtho(n);
  var y0 := cross(n, x0);
  var cs := Cos(spin); var ss := Sin(spin);
  var x := add(scale(x0, cs), scale(y0, ss));
  var y := add(scale(x0, -ss), scale(y0, cs));
  var rings: TFloatArray := [1.0, 0.92, 0.72, 0.42, 0.0];
  var base := count;
  for var f in rings do
  begin
    var z := h * Sqrt(Max(1 - f * f, 0));
    for var k := 0 to segs do
    begin
      var a := (k / segs) * TAU;
      var ca := Cos(a); var sa := Sin(a);
      var d: TVec := [x[0] * ca + y[0] * sa, x[1] * ca + y[1] * sa, x[2] * ca + y[2] * sa];
      var f0: Float := 0;
      if f = 0 then f0 := 1;
      var kn := Max(z / (h * h), f0);
      var kd := f / (r * r);
      var nn: TVec := [d[0] * kd + n[0] * kn, d[1] * kd + n[1] * kn, d[2] * kd + n[2] * kn];
      var p: TVec := [c[0] + d[0] * r * f + n[0] * z, c[1] + d[1] * r * f + n[1] * z, c[2] + d[2] * r * f + n[2] * z];
      push(p, nn, [f * ca, f * sa], m, 0);
    end;
  end;
  var nc := segs + 1;
  for var i := 0 to rings.Length - 2 do
    for var j := 0 to nc - 2 do
    begin
      var a := base + i * nc + j;
      idx.Add(a); idx.Add(a + nc); idx.Add(a + 1); idx.Add(a + 1); idx.Add(a + nc); idx.Add(a + nc + 1);
    end;
end;

procedure TMesh.screw(m: TMat; const c, n: TVec; r, seed: Float);
begin
  dome(m, c, n, r, r * 0.32, 8, hash(seed) * TAU);
end;

procedure TMesh.bolt(m: TMat; const c: TVec; n: TVec; r: Float);
begin
  n := normalize(n);
  lathe(m, c, n, [V2(r * 1.5, 0), V2(r * 1.5, r * 0.15), V2(0, r * 0.15)], 12, false);
  lathe(m, add(c, scale(n, r * 0.15)), n, [V2(r, 0), V2(r, r * 0.65), V2(r * 0.85, r * 0.75), V2(0, r * 0.75)], 6, false);
end;

function TMesh.toTyped: Variant;
begin
  result := NewObj;
  result.pos := F32(Variant(pos));
  result.nrm := F32(Variant(nrm));
  result.col := F32(Variant(col));
  result.uv := F32(Variant(uv));
  result.mat := F32(Variant(mat));
  result.idx := U32(Variant(idx));
end;

procedure TMesh.makeTyped;
begin
  pos := TFloatArray(F32(Variant(pos)));
  nrm := TFloatArray(F32(Variant(nrm)));
  col := TFloatArray(F32(Variant(col)));
  uv := TFloatArray(F32(Variant(uv)));
  mat := TFloatArray(F32(Variant(mat)));
  idx := TIntArray(U32(Variant(idx)));
end;

function interleave(mesh: TMesh): Variant;
begin
  result := interleave(Variant(mesh.pos), Variant(mesh.nrm), Variant(mesh.col), Variant(mesh.uv), Variant(mesh.mat));
end;

function interleave(pos, nrm, col, uv, mt_: Variant): Variant;
begin
  var n := ArrLen(pos) div 3;
  var out := F32(n * 16);
  for var i := 0 to n - 1 do
  begin
    var o := i * 16;
    out[o] := pos[i * 3]; out[o + 1] := pos[i * 3 + 1]; out[o + 2] := pos[i * 3 + 2];
    out[o + 3] := nrm[i * 3]; out[o + 4] := nrm[i * 3 + 1]; out[o + 5] := nrm[i * 3 + 2];
    out[o + 6] := col[i * 4]; out[o + 7] := col[i * 4 + 1]; out[o + 8] := col[i * 4 + 2]; out[o + 9] := col[i * 4 + 3];
    out[o + 10] := uv[i * 2]; out[o + 11] := uv[i * 2 + 1];
    out[o + 12] := mt_[i * 4]; out[o + 13] := mt_[i * 4 + 1]; out[o + 14] := mt_[i * 4 + 2]; out[o + 15] := mt_[i * 4 + 3];
  end;
  result := out;
end;

//#############################################################################
// triangulation
//#############################################################################

function triangulate(const outline: TVecArray): TTriangulation;
begin
  var none: TVecArrays := [];
  result := triangulate(outline, none);
end;

// Ear-clipping triangulation of a simple polygon with holes (stand-in for the
// earcutr crate). Holes are joined to the outline by bridges. Returns the
// points (outline then holes) and triangle indices into them, counter-clockwise.
function triangulate(const outline: TVecArray; const holes: TVecArrays): TTriangulation;
var
  pts: TVecArray;
  ring: TIntArray;

  function area(const rg: TIntArray): Float;
  begin
    var a: Float := 0;
    for var i := 0 to rg.Length - 1 do
    begin
      var p := pts[rg[i]]; var q := pts[rg[(i + 1) mod rg.Length]];
      a := a + p[0] * q[1] - q[0] * p[1];
    end;
    result := a / 2;
  end;

  function o(const p, q, r: TVec): Float;
  begin
    result := MathSign((q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]));
  end;

  function segX(const a, b, c, d: TVec): Boolean;
  begin
    result := (o(a, b, c) * o(a, b, d) < 0) and (o(c, d, a) * o(c, d, b) < 0);
  end;

  function cr(a, b, c: Integer): Float;
  begin
    result := (pts[b][0] - pts[a][0]) * (pts[c][1] - pts[a][1]) - (pts[b][1] - pts[a][1]) * (pts[c][0] - pts[a][0]);
  end;

  function s3(const u, v, w: TVec): Float;
  begin
    result := (v[0] - u[0]) * (w[1] - u[1]) - (v[1] - u[1]) * (w[0] - u[0]);
  end;

  // strict: any point on or in the triangle spoils it; loose: only points strictly inside.
  function inside(p, a, b, c: Integer; loose: Boolean): Boolean;
  begin
    var PP := pts[p]; var PA := pts[a]; var PB := pts[b]; var PC := pts[c];
    var e: Float := 0;
    if loose then e := 1e-15;
    result := (s3(PA, PB, PP) >= e) and (s3(PB, PC, PP) >= e) and (s3(PC, PA, PP) >= e);
  end;

  function findEar(mode: Integer): Integer;
  begin
    var n := ring.Length;
    for var i := 0 to n - 1 do
    begin
      var a := ring[(i + n - 1) mod n]; var b := ring[i]; var c := ring[(i + 1) mod n];
      if cr(a, b, c) <= 1e-18 then continue;
      if mode = 2 then exit(i); // last resort: any convex corner
      var ear := true;
      var j := 0;
      while (j < n) and ear do
      begin
        var p := ring[j];
        if (p <> a) and (p <> b) and (p <> c) then
        begin
          var PP := pts[p];
          if not (((PP[0] = pts[a][0]) and (PP[1] = pts[a][1])) or ((PP[0] = pts[b][0]) and (PP[1] = pts[b][1])) or ((PP[0] = pts[c][0]) and (PP[1] = pts[c][1]))) then
          begin
            // (as earcut: only a reflex or flat vertex inside can spoil an ear)
            if not ((mode = 0) and (cr(ring[(j + n - 1) mod n], p, ring[(j + 1) mod n]) > 0)) then
              if inside(p, a, b, c, mode = 1) then ear := false;
          end;
        end;
        Inc(j);
      end;
      if ear then exit(i);
    end;
    result := -1;
  end;

  function maxX(const r: TIntArray): Float;
  begin
    result := -Inf;
    for var i in r do result := Max(result, pts[i][0]);
  end;

  function angTo(const v, q: TVec): Float;
  begin
    result := ArcTan2(q[1] - v[1], q[0] - v[0]);
  end;

  function wrapA(a: Float): Float;
  begin
    result := RemEuclid(a, TAU);
  end;

begin
  pts := [];
  for var p in outline do pts.Add(p);
  for var h in holes do for var p in h do pts.Add(p);
  ring := [];
  for var i := 0 to outline.Length - 1 do ring.Add(i);
  if area(ring) < 0 then ring.Reverse;
  // Bridge each hole (clockwise) from its rightmost point to a visible outline vertex.
  var off := outline.Length;
  var holeRings: array of TIntArray := [];
  for var h in holes do
  begin
    var r: TIntArray := [];
    for var i := 0 to h.Length - 1 do r.Add(off + i);
    off := off + h.Length;
    if area(r) > 0 then r.Reverse;
    holeRings.Add(r);
  end;
  holeRings.Sort(function (a, b: TIntArray): Integer begin result := Sign(maxX(b) - maxX(a)); end);
  for var h in holeRings do
  begin
    var hi := 0;
    for var k := 1 to h.Length - 1 do if pts[h[k]][0] > pts[h[hi]][0] then hi := k;
    var hp := pts[h[hi]];
    var best := -1;
    var bd := Inf;
    // Only vertices right of the hole's rightmost point.
    for var k := 0 to ring.Length - 1 do
    begin
      var p := pts[ring[k]];
      if p[0] <= hp[0] then continue;
      var d := Sqr(p[0] - hp[0]) + Sqr(p[1] - hp[1]);
      if d >= bd then continue;
      var ok := true;
      var e := 0;
      while (e < ring.Length) and ok do
      begin
        var a := ring[e]; var b := ring[(e + 1) mod ring.Length];
        if not ((a = ring[k]) or (b = ring[k])) then
          if segX(hp, p, pts[a], pts[b]) then ok := false;
        Inc(e);
      end;
      if ok then
      begin
        bd := d;
        best := k;
      end;
    end;
    if best < 0 then best := 0;
    // The vertex may be on the ring more than once (an earlier bridge ends
    // there): join at the occurrence whose corner the bridge leaves through.
    begin
      var v := pts[ring[best]];
      for var k := 0 to ring.Length - 1 do
      begin
        if ring[k] <> ring[best] then continue;
        var prev := pts[ring[(k + ring.Length - 1) mod ring.Length]]; var next := pts[ring[(k + 1) mod ring.Length]];
        var an := angTo(v, next);
        if wrapA(angTo(v, hp) - an) < wrapA(angTo(v, prev) - an) then
        begin
          best := k;
          break;
        end;
      end;
    end;
    var nr: TIntArray := [];
    for var k := 0 to best do nr.Add(ring[k]);
    for var k := hi to h.Length - 1 do nr.Add(h[k]);
    for var k := 0 to hi - 1 do nr.Add(h[k]);
    nr.Add(h[hi]);
    nr.Add(ring[best]);
    for var k := best + 1 to ring.Length - 1 do nr.Add(ring[k]);
    ring := nr;
  end;
  var tris: TIntArray := [];
  var guard := 0;
  while (ring.Length > 3) and (guard < 100000) do
  begin
    Inc(guard);
    var i := findEar(0);
    if i < 0 then i := findEar(1);
    if i < 0 then i := findEar(2);
    if i < 0 then
    begin
      // only flat corners left: drop one
      ring.Delete(0);
      continue;
    end;
    var n := ring.Length;
    tris.Add(ring[(i + n - 1) mod n]); tris.Add(ring[i]); tris.Add(ring[(i + 1) mod n]);
    ring.Delete(i);
  end;
  if ring.Length = 3 then
  begin
    tris.Add(ring[0]); tris.Add(ring[1]); tris.Add(ring[2]);
  end;
  result.pts := pts;
  result.tris := tris;
end;

//#############################################################################
// airfoils
//#############################################################################

function naca(x, t, m: Float): TVec;
begin
  x := Min(Max(x, 0), 1);
  var yt := 5 * t * (0.2969 * Sqrt(x) - 0.126 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1036 * x * x * x * x);
  var p := 0.4;
  var yc: Float;
  if x < p then yc := (m / (p * p)) * (2 * p * x - x * x)
  else yc := (m / ((1 - p) * (1 - p))) * (1 - 2 * p + 2 * p * x - x * x);
  result := [yc, Max(yt, 0)];
end;

function sect(const le: TVec; c: Float; const cdir, up: TVec; tf: Float = 1): TSect;
begin
  result := new TSect;
  result.le := le;
  result.c := c;
  result.cdir := cdir;
  result.up := up;
  result.tf := tf;
end;

constructor TFoil.Create(aat: TSectFn; at_: Float; acamber: Float);
begin
  at := aat;
  t := at_;
  camber := acamber;
end;

function TFoil.pt(s, xc, side, nose: Float): TVec;
begin
  result := ptK(at(s), xc, side, nose);
end;

function TFoil.ptK(k: TSect; xc, side, nose: Float): TVec;
begin
  var nc := naca(xc, t, camber);
  var yc := nc[0]; var yt := nc[1];
  if nose >= 0 then yt := yt * 0.88 * Sqrt(Min(Max(xc - nose, 0) / 0.07, 1));
  var a := xc * k.c; var b := k.c * (yc + side * yt * k.tf);
  result := [k.le[0] + k.cdir[0] * a + k.up[0] * b, k.le[1] + k.cdir[1] * a + k.up[1] * b, k.le[2] + k.cdir[2] * a + k.up[2] * b];
end;

procedure TFoil.skin(mesh: TMesh; m: TMat; s0, s1: Float; ns: Integer; x0, x1: TFloatFn; nx: Integer; nose: Boolean);
begin
  var k := at((s0 + s1) * 0.5);
  var ds := sub(at(s1).le, at(s0).le);
  var flip := dot(cross(ds, scale(k.cdir, -1)), k.up) < 0;
  var rows: TSPRows := [];
  for var i := 0 to ns do
  begin
    var s := s0 + ((s1 - s0) * i) / ns;
    var a := x0(s); var b := x1(s);
    var ks := at(s);
    var c := ks.c;
    var row: TSPRow := [];
    for var j := 0 to 2 * nx do
    begin
      var side, w: Float;
      if j <= nx then begin side := 1; w := 1 - j / nx; end
      else begin side := -1; w := (j - nx) / nx; end;
      var xc := a + (b - a) * (1 - Cos(w * FRAC_PI_2));
      var wear: Float;
      if nose then wear := 0.2 * (1 - smoothstep(0, 0.08, xc - a))
      else wear := 1 - smoothstep(0, 0.1, xc);
      var nz: Float := -1;
      if nose then nz := a;
      row.Add(SP(ptK(ks, xc, side, nz), s, side * xc * c, wear));
    end;
    rows.Add(row);
  end;
  mesh.grid(m, rows, false, flip);
end;

procedure TFoil.web(mesh: TMesh; m: TMat; s0, s1: Float; ns: Integer; x: TFloatFn);
begin
  mesh.patch(m, ns, 2, false, function (a, b: Float): TSP
    begin
      var s := s0 + (s1 - s0) * a;
      var p := vlerp(pt(s, x(s), 1, -1), pt(s, x(s), -1, -1), b);
      result := SP(p, s, b, 0);
    end);
end;

procedure TFoil.cap(mesh: TMesh; m: TMat; s, a, b: Float; nose: Boolean);
begin
  var n := 16;
  var ring: TVecArray := [];
  for var j := 0 to 2 * n do
  begin
    var side, w: Float;
    if j <= n then begin side := 1; w := 1 - j / n; end
    else begin side := -1; w := (j - n) / n; end;
    var xc := a + (b - a) * (1 - Cos(w * FRAC_PI_2));
    var nz: Float := -1;
    if nose then nz := a;
    ring.Add(pt(s, xc, side, nz));
  end;
  ring.Pop;
  var k := at(s);
  var c := pt(s, (a + b) * 0.5, 0, -1);
  var span := normalize(cross(k.cdir, k.up));
  mesh.fan(m, c, ring, span);
end;

//#############################################################################
// cutouts
//#############################################################################

function sdPoly(const p: TVec; const v: TVecArray): Float;
begin
  var d := Sqr(p[0] - v[0][0]) + Sqr(p[1] - v[0][1]);
  var s: Float := 1;
  var n := v.Length;
  var j := n - 1;
  for var i := 0 to n - 1 do
  begin
    var ex := v[j][0] - v[i][0]; var ey := v[j][1] - v[i][1];
    var wx := p[0] - v[i][0]; var wy := p[1] - v[i][1];
    var t := Min(Max((wx * ex + wy * ey) / (ex * ex + ey * ey), 0), 1);
    var bx := wx - ex * t; var by := wy - ey * t;
    d := Min(d, bx * bx + by * by);
    var c0 := p[1] >= v[i][1]; var c1 := p[1] < v[j][1]; var c2 := ex * wy > ey * wx;
    if (c0 and c1 and c2) or ((not c0) and (not c1) and (not c2)) then s := -s;
    j := i;
  end;
  result := s * Sqrt(d);
end;

function cutBy(pattern: Float): Boolean;
begin
  result := (pattern = pat.FUSE) or (pattern = pat.LINING) or (pattern = pat.COWL) or (pattern = P_TEX);
end;

function wellCutBy(pattern: Float): Boolean;
begin
  result := (pattern = pat.FUSE) or (pattern = pat.COWL);
end;

//#############################################################################
// moving pieces
//#############################################################################

class function Input.mk(const aid: String): TInput;
begin
  result := new TInput;
  result.id := aid;
end;

class function Input.mk(const aid: String; aarg: Integer): TInput;
begin
  result := new TInput;
  result.id := aid;
  result.arg := aarg;
end;

class function Input.Aileron(side: Integer): TInput; begin result := mk('Aileron', side); end;
class function Input.Elevator: TInput; begin result := mk('Elevator'); end;
class function Input.Rudder: TInput; begin result := mk('Rudder'); end;
class function Input.Pitch: TInput; begin result := mk('Pitch'); end;
class function Input.Roll: TInput; begin result := mk('Roll'); end;
class function Input.Yaw: TInput; begin result := mk('Yaw'); end;
class function Input.Flaps: TInput; begin result := mk('Flaps'); end;
class function Input.FlapLever: TInput; begin result := mk('FlapLever'); end;
class function Input.Slats: TInput; begin result := mk('Slats'); end;
class function Input.Spoiler(side: Integer): TInput; begin result := mk('Spoiler', side); end;
class function Input.Gear: TInput; begin result := mk('Gear'); end;
class function Input.GearHandle: TInput; begin result := mk('GearHandle'); end;
class function Input.Compress(k: Integer): TInput; begin result := mk('Compress', k); end;
class function Input.Wheel(k: Integer): TInput; begin result := mk('Wheel', k); end;
class function Input.Steer: TInput; begin result := mk('Steer'); end;
class function Input.Prop: TInput; begin result := mk('Prop'); end;
class function Input.Throttle: TInput; begin result := mk('Throttle'); end;
class function Input.Trim: TInput; begin result := mk('Trim'); end;
class function Input.Master: TInput; begin result := mk('Master'); end;
class function Input.Ignition: TInput; begin result := mk('Ignition'); end;
class function Input.FuelControl(k: Integer): TInput; begin result := mk('FuelControl', k); end;
class function Input.Battery(k: Integer): TInput; begin result := mk('Battery', k); end;
class function Input.Mixture: TInput; begin result := mk('Mixture'); end;
class function Input.ParkingBrake: TInput; begin result := mk('ParkingBrake'); end;
class function Input.Brake(side: Integer): TInput; begin result := mk('Brake', side); end;
class function Input.LandingLights: TInput; begin result := mk('LandingLights'); end;
class function Input.FuelValve: TInput; begin result := mk('FuelValve'); end;
class function Input.PropControl: TInput; begin result := mk('PropControl'); end;
class function Input.CowlFlaps: TInput; begin result := mk('CowlFlaps'); end;
class function Input.Reverser: TInput; begin result := mk('Reverser'); end;
class function Input.Mach: TInput; begin result := mk('Mach'); end;
class function Input.Canopy: TInput; begin result := mk('Canopy'); end;
class function Input.Speedbrake: TInput; begin result := mk('Speedbrake'); end;
class function Input.NdRange: TInput; begin result := mk('NdRange'); end;

function inputEq(a, b: TInput): Boolean;
begin
  result := (a.id = b.id) and SameValue(a.arg, b.arg);
end;

var
  FDriveNone: TDrive;

// (inside TDrive the field `input` hides the class `Input`)
function GearInput: TInput;
begin
  result := Input.Gear;
end;

constructor TDrive.Create(ainput: TInput; again: Float; acurve: TCurve = nil; aoffset: Float = 0);
begin
  input := ainput;
  gain := again;
  if acurve = nil then
  begin
    acurve := new TCurve;
    acurve.kind := 'lin';
  end;
  curve := acurve;
  offset_ := aoffset;
end;

class function TDrive.Make(ainput: TInput; again: Float): TDrive;
begin
  result := TDrive.Create(ainput, again);
end;

class function TDrive.NONE: TDrive;
begin
  if FDriveNone = nil then FDriveNone := TDrive.Create(GearInput, 0);
  result := FDriveNone;
end;

function TDrive.smooth(a, b: Float): TDrive;
begin
  var c := new TCurve;
  c.kind := 'smooth'; c.a := a; c.b := b;
  result := TDrive.Create(input, gain, c, offset_);
end;

function TDrive.pulse(a, b, c, d: Float): TDrive;
begin
  var cv := new TCurve;
  cv.kind := 'pulse'; cv.a := a; cv.b := b; cv.c := c; cv.d := d;
  result := TDrive.Create(input, gain, cv, offset_);
end;

function TDrive.offset(o: Float): TDrive;
begin
  result := TDrive.Create(input, gain, curve, o);
end;

function TDrive.eval(x: Float): Float;
begin
  if gain = 0 then exit(offset_);
  var c := curve;
  var y: Float;
  if c.kind = 'smooth' then y := smoothstep(c.a, c.b, x)
  else if c.kind = 'pulse' then y := smoothstep(c.a, c.b, x) * (1 - smoothstep(c.c, c.d, x))
  else y := x;
  result := offset_ + gain * y;
end;

function mkAnim(const kind: String): TAnim;
begin
  result := new TAnim;
  result.kind := kind;
end;

function mkMove(t0, t1, s: TDrive; const dir: TVec): TAnim;
begin
  result := mkAnim('move');
  result.turn := [t0, t1];
  result.slide := s;
  result.dir := dir;
end;

class function Anim.Fixed: TAnim; begin result := mkAnim('fixed'); end;
class function Anim.NoseLeg: TAnim; begin result := mkAnim('noseLeg'); end;
class function Anim.LinkUpper: TAnim; begin result := mkAnim('linkUpper'); end;
class function Anim.LinkLower: TAnim; begin result := mkAnim('linkLower'); end;

class function Anim.MainLeg(side: Integer): TAnim;
begin
  result := mkAnim('mainLeg');
  result.side := side;
end;

class function Anim.hinge(d: TDrive): TAnim;
begin
  result := mkMove(d, TDrive.NONE, TDrive.NONE, [0.0, 0.0, 0.0]);
end;

class function Anim.hinge2(a, b: TDrive): TAnim;
begin
  result := mkMove(a, b, TDrive.NONE, [0.0, 0.0, 0.0]);
end;

class function Anim.slide(d: TDrive; const dir: TVec): TAnim;
begin
  result := mkMove(TDrive.NONE, TDrive.NONE, d, dir);
end;

class function Anim.turnSlide(t, s: TDrive; const dir: TVec): TAnim;
begin
  result := mkMove(t, TDrive.NONE, s, dir);
end;

function animUses(anim: TAnim; i: TInput): Boolean;
begin
  if anim.kind <> 'move' then exit(false);
  for var d in [anim.turn[0], anim.turn[1], anim.slide] do
    if (d.gain <> 0) and inputEq(d.input, i) then exit(true);
  result := false;
end;

function mkRole(const aid: String): TRole;
begin
  result := new TRole;
  result.id := aid;
end;

function mkRoleA(const aid: String; aarg: Integer): TRole;
begin
  result := new TRole;
  result.id := aid;
  result.arg := aarg;
end;

class function Role.Other: TRole; begin result := mkRole('Other'); end;
class function Role.Aileron(side: Integer): TRole; begin result := mkRoleA('Aileron', side); end;
class function Role.Flap(side: Integer): TRole; begin result := mkRoleA('Flap', side); end;
class function Role.Elevator: TRole; begin result := mkRole('Elevator'); end;
class function Role.Rudder: TRole; begin result := mkRole('Rudder'); end;
class function Role.Stab: TRole; begin result := mkRole('Stab'); end;
class function Role.Prop: TRole; begin result := mkRole('Prop'); end;
class function Role.WingStructure(side: Integer): TRole; begin result := mkRoleA('WingStructure', side); end;
class function Role.TailStructure: TRole; begin result := mkRole('TailStructure'); end;
class function Role.TailCone: TRole; begin result := mkRole('TailCone'); end;
class function Role.Gear(leg: Integer): TRole; begin result := mkRoleA('Gear', leg); end;

function isStructure(r: TRole): Boolean;
begin
  result := (r.id = 'WingStructure') or (r.id = 'TailStructure');
end;

// (inside TBuilder the method `role` hides the class `Role`)
function OtherRole: TRole;
begin
  result := Role.Other;
end;

function mulX(const v: TVec): TVec;
begin
  result := [-v[0], v[1], v[2]];
end;

//#############################################################################
// TBuilder
//#############################################################################

function TBuilder.add(const name: String; group: Integer; mesh: TMesh; anim: TAnim; const pivot, axis: TVec; parent: Integer = -1): Integer;
begin
  var p := new TPiece;
  p.name := name;
  p.mesh := mesh;
  p.group := group;
  p.parent := parent;
  p.pivot := pivot;
  p.axis := normalizeOrZero(axis);
  p.anim := anim;
  p.role := OtherRole;
  p.vis := Vis_Always;
  p.glass := false;
  p.occluder := true;
  p.hotspot := JNull;
  p.cut := false;
  pieces.Add(p);
  result := pieces.Length - 1;
end;

function TBuilder.fixed(const name: String; group: Integer; mesh: TMesh): Integer;
begin
  result := add(name, group, mesh, Anim.Fixed, [0.0, 0.0, 0.0], [1.0, 0.0, 0.0], -1);
end;

function TBuilder.pair(const name: array of String; const group: array of Integer; mesh: TMesh; anim: TAnimFn; const pivot, axis: TVec): TPairIdx;
begin
  result := pair(name, group, mesh, anim, pivot, axis, [-1, -1]);
end;

function TBuilder.pair(const name: array of String; const group: array of Integer; mesh: TMesh; anim: TAnimFn; const pivot, axis: TVec; const parent: array of Integer): TPairIdx;
begin
  var left := mesh.mirrorX;
  // Mirroring flips the sense of rotation: flip the axis back so equal angles move both sides the same way.
  var mx := mulX(axis);
  result.l := add(name[0], group[0], left, anim(-1), mulX(pivot), [-mx[0], -mx[1], -mx[2]], parent[0]);
  result.r := add(name[1], group[1], mesh, anim(1), pivot, axis, parent[1]);
end;

function TBuilder.role(i: Integer; r: TRole): TBuilder;
begin
  pieces[i].role := r;
  result := self;
end;

// Static pieces that mix surfaces with openings cut in them and plain ones
// are split, so the plain part can be drawn without discarding fragments.
procedure splitCut(var pieces: TPieceArray);
begin
  var n := pieces.Length;
  for var k := 0 to n - 1 do
  begin
    var p := pieces[k];
    if (p.anim.kind <> 'fixed') or p.glass then continue;
    var m := p.mesh;
    var nCut := 0;
    var t := 0;
    while t < m.idx.Length do
    begin
      if cutBy(m.mat[m.idx[t] * 4 + 1]) then Inc(nCut);
      t := t + 3;
    end;
    if (nCut = 0) or (nCut * 3 = m.idx.Length) then continue;
    var parts: array of TMesh := [TMesh.Create, TMesh.Create];
    for var side := 0 to 1 do
    begin
      var part := parts[side];
      var remap := TIntArray(I32(m.count));
      for var i := 0 to m.count - 1 do remap[i] := -1;
      t := 0;
      while t < m.idx.Length do
      begin
        if cutBy(m.mat[m.idx[t] * 4 + 1]) = (side = 0) then
          for var q := 0 to 2 do
          begin
            var i := m.idx[t + q];
            if remap[i] < 0 then remap[i] := part.pushFrom(m, i);
            part.idx.Add(remap[i]);
          end;
        t := t + 3;
      end;
    end;
    p.mesh := parts[0];
    var np := new TPiece;
    np.name := p.name;
    np.mesh := parts[1];
    np.group := p.group;
    np.parent := -1;
    np.pivot := [0.0, 0.0, 0.0];
    np.axis := [1.0, 0.0, 0.0];
    np.anim := Anim.Fixed;
    np.role := p.role;
    np.vis := Vis_Always;
    np.glass := false;
    np.occluder := p.occluder;
    np.hotspot := JNull;
    np.cut := false;
    pieces.Add(np);
  end;
end;

//#############################################################################
// TModel
//#############################################################################

constructor TModel.Create(const apieces: TPieceArray);
begin
  pieces := apieces;
  groups := JNull;
end;

class function TModel.finish(pieces: TPieceArray): TModel;
begin
  splitCut(pieces);
  for var p in pieces do
  begin
    var cut := false;
    var i := 1;
    while i < p.mesh.mat.Length do
    begin
      if cutBy(p.mesh.mat[i]) then
      begin
        cut := true;
        break;
      end;
      i := i + 4;
    end;
    p.cut := cut;
    p.mesh.makeTyped;
  end;
  result := TModel.Create(pieces);
end;

type
  TLampAcc = record
    piece, id, n: Integer;
    s: TVec;
  end;

function TModel.lamps: TLampArray;
begin
  var acc: array of TLampAcc := [];
  for var pi := 0 to pieces.Length - 1 do
  begin
    var m := pieces[pi].mesh;
    var n := m.pos.Length div 3;
    for var i := 0 to n - 1 do
    begin
      if (m.mat[i * 4] <> mat.LAMP) or (m.mat[i * 4 + 3] > lamp.LANDING + 0.5) then continue;
      var id := Round(MathRound(m.mat[i * 4 + 3]));
      var at: TVec := [m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2]];
      var found := -1;
      for var e := 0 to acc.Length - 1 do
        if (acc[e].piece = pi) and (acc[e].id = id) and (vlength(sub(scale(acc[e].s, 1 / acc[e].n), at)) < 0.6) then
        begin
          found := e;
          break;
        end;
      if found >= 0 then
      begin
        acc[found].s := add(acc[found].s, at);
        acc[found].n := acc[found].n + 1;
      end else
      begin
        var l: TLampAcc;
        l.piece := pi; l.id := id; l.s := at; l.n := 1;
        acc.Add(l);
      end;
    end;
  end;
  result := [];
  for var l in acc do
  begin
    var o: TLampAt;
    o.piece := l.piece;
    o.at := scale(l.s, 1 / l.n);
    o.id := l.id;
    result.Add(o);
  end;
end;

function TModel.bounds: TVecArray;
begin
  var lo: TVec := [Inf, Inf, Inf];
  var hi: TVec := [-Inf, -Inf, -Inf];
  for var p in pieces do
  begin
    if p.glass or (p.vis = Vis_Chute) then continue;
    var a := p.mesh.pos;
    var i := 0;
    while i < a.Length do
    begin
      if IsFiniteJS(a[i]) and IsFiniteJS(a[i + 1]) and IsFiniteJS(a[i + 2]) then
        for var c := 0 to 2 do
        begin
          if a[i + c] < lo[c] then lo[c] := a[i + c];
          if a[i + c] > hi[c] then hi[c] := a[i + c];
        end;
      i := i + 3;
    end;
  end;
  result := [scale(add(lo, hi), 0.5), scale(sub(hi, lo), 0.5)];
end;

//#############################################################################
// shared parts
//#############################################################################

procedure inspectionPlate(m: TMesh; const c, n, up: TVec; r: Float; screws: Integer);
begin
  m.disc(WHITE, c, n, up, r, 28);
  var x := normalize(cross(up, n)); var y := up;
  for var k := 0 to screws - 1 do
  begin
    var a := (k / screws) * TAU + 0.3;
    var p := add(add(c, scale(add(scale(x, Cos(a)), scale(y, Sin(a))), r - 0.011)), scale(n, 0.0003));
    m.screw(SCREW_PAINT, p, n, 0.0045, c[0] * 9 + c[2] * 3 + k);
  end;
end;

function inset(const p, mid: TVec): TVec;
begin
  result := add(p, scale(normalizeOrZero(sub(mid, p)), 0.004));
end;

procedure structure(f: TFoil; m: TMesh; s0, s1: Float; const spars: TFloatArray; const ribs: TVecArray);
begin
  var ns := Max(Ceil((s1 - s0) / 0.15), 2);
  for var xc in spars do
  begin
    // A vertical web with a cap strip along each edge.
    m.patch(PRIMER, ns, 1, false, function (a, bb: Float): TSP
      begin
        var s := s0 + (s1 - s0) * a;
        var t := f.pt(s, xc, 1, -1); var b := f.pt(s, xc, -1, -1);
        var mid := scale(add(t, b), 0.5);
        result := SP(vlerp(inset(t, mid), inset(b, mid), bb), s, bb, 0);
      end);
    for var side in [1.0, -1.0] do
    begin
      var pts: TVecArray := [];
      for var k := 0 to ns do
      begin
        var s := s0 + ((s1 - s0) * k) / ns;
        pts.Add(inset(f.pt(s, xc, side, -1), f.pt(s, xc, -side, -1)));
      end;
      m.tube(ALU, pts, lambda (t: Float): Float => 0.011, 6, true);
    end;
  end;
  for var rb in ribs do
  begin
    var s := rb[0]; var a := rb[1]; var bb := rb[2];
    var n := 14;
    var ring: TVecArray := [];
    for var j := 0 to 2 * n do
    begin
      var side, w: Float;
      if j <= n then begin side := 1; w := 1 - j / n; end
      else begin side := -1; w := (j - n) / n; end;
      var xc := a + (bb - a) * (1 - Cos(w * FRAC_PI_2));
      ring.Add(inset(f.pt(s, xc, side, -1), f.pt(s, xc, -side, -1)));
    end;
    ring.Pop;
    var k := f.at(s);
    var c := f.pt(s, (a + bb) * 0.5, 0, -1);
    m.fan(PRIMER, c, ring, normalize(cross(k.cdir, k.up)));
  end;
end;

//#############################################################################
// landing gear
//#############################################################################

procedure wheel(m: TMesh; const c, axis: TVec; r, halfW, rim: Float; brake: Boolean);
begin
  var tyreRaw: TVecArray := [V2(0.45, -0.8), V2(0.58, -0.97), V2(0.74, -1), V2(0.87, -0.92), V2(0.96, -0.72), V2(1, -0.4),
                             V2(1, 0.4), V2(0.96, 0.72), V2(0.87, 0.92), V2(0.74, 1), V2(0.58, 0.97), V2(0.45, 0.8)];
  var tyre: TVecArray := [];
  for var q in tyreRaw do tyre.Add(V2(rim + (r - rim) * ((q[0] - 0.45) / 0.55), q[1] * halfW));
  m.lathe(RUBBER.pat(pat.TREAD), c, axis, tyre, 48, true);
  var hub := mt(mat.SATIN, 0.55, 0.56, 0.57);
  var u := anyOrtho(axis);
  var w := cross(axis, u);
  for var s in [-1.0, 1.0] do
  begin
    var raw: TVecArray := [V2(rim + 0.008, 0.8), V2(rim + 0.008, 0.88), V2(rim - 0.004, 0.86), V2(rim * 0.8, 0.75),
                           V2(rim * 0.62, 0.78), V2(rim * 0.4, 0.88), V2(rim * 0.22, 0.92), V2(0, 0.92)];
    var p: TVecArray := [];
    for var q in raw do p.Add(V2(q[0], q[1] * halfW * s));
    if s < 0 then p.Reverse;
    m.lathe(hub, c, axis, p, 32, false);
    for var k := 0 to 5 do
    begin
      var a := (k / 6) * TAU;
      var q := add(add(c, scale(add(scale(u, Cos(a)), scale(w, Sin(a))), rim * 0.52)), scale(axis, halfW * 0.83 * s));
      m.bolt(STEEL, q, scale(axis, s), 0.0045);
    end;
  end;
  var q := add(add(c, scale(u, rim * 0.72)), scale(axis, halfW * 0.8));
  m.tube(STEEL, [q, add(q, scale(axis, 0.02))], lambda (t: Float): Float => 0.003, 6, true);
  if brake then
    m.lathe(mt(mat.STEEL, 0.4, 0.36, 0.33).x(2), sub(c, scale(axis, halfW + 0.012)), axis,
      [V2(rim * 0.75, 0), V2(rim * 1.18, 0), V2(rim * 1.18, 0.006), V2(rim * 0.75, 0.006), V2(rim * 0.75, 0)], 40, false);
end;

//#############################################################################
// ambient occlusion
//#############################################################################

// Averages each vertex's AO with its neighbours within r that face the same way.
procedure smoothAo(m: TMesh; r: Float);
begin
  var n := m.count;
  var cells := NewMap;
  var ir := 1 / r;
  var kx := TIntArray(I32(n)); var ky := TIntArray(I32(n)); var kz := TIntArray(I32(n));
  for var i := 0 to n - 1 do
  begin
    kx[i] := Floor(m.pos[i * 3] * ir);
    ky[i] := Floor(m.pos[i * 3 + 1] * ir);
    kz[i] := Floor(m.pos[i * 3 + 2] * ir);
    var k: Float := (kx[i] + 4096) * 67108864.0 + (ky[i] + 4096) * 8192.0 + (kz[i] + 4096);
    var l := cells.get(k);
    if not Truthy(l) then
    begin
      l := NewArr;
      cells.set(k, l);
    end;
    l.push(i);
  end;
  var out := TFloatArray(F32(n));
  var r2 := r * r;
  for var i := 0 to n - 1 do
  begin
    var px := m.pos[i * 3]; var py := m.pos[i * 3 + 1]; var pz := m.pos[i * 3 + 2];
    var nx := m.nrm[i * 3]; var ny := m.nrm[i * 3 + 1]; var nz := m.nrm[i * 3 + 2];
    var sum: Float := 0; var wsum: Float := 0;
    for var dx := -1 to 1 do
      for var dy := -1 to 1 do
        for var dz := -1 to 1 do
        begin
          var key: Float := (kx[i] + dx + 4096) * 67108864.0 + (ky[i] + dy + 4096) * 8192.0 + (kz[i] + dz + 4096);
          var list := cells.get(key);
          if not Truthy(list) then continue;
          var la := TIntArray(list);
          for var j in la do
          begin
            var ex := m.pos[j * 3] - px; var ey := m.pos[j * 3 + 1] - py; var ez := m.pos[j * 3 + 2] - pz;
            var d2 := ex * ex + ey * ey + ez * ez;
            var nd := m.nrm[j * 3] * nx + m.nrm[j * 3 + 1] * ny + m.nrm[j * 3 + 2] * nz;
            if (d2 > r2) or (nd < 0.8) then continue;
            var w := Exp(-d2 / (r2 * 0.35)) * (nd - 0.8) * 5;
            sum := sum + m.col[j * 4 + 3] * w;
            wsum := wsum + w;
          end;
        end;
    if wsum > 0 then out[i] := sum / wsum else out[i] := m.col[i * 4 + 3];
  end;
  for var i := 0 to n - 1 do m.col[i * 4 + 3] := out[i];
end;

procedure bakeAo(const pieces: TPieceArray; const cfg: TAoCfg);
var
  vox, inv, reach: Float;
  lo: TVec;
  dim, cdim: TIntArray;
  grid, coarse: TIntArray;

  function exitT(qa, da, l, h: Float): Float;
  begin
    if da > 1e-6 then result := (h - qa) / da
    else if da < -1e-6 then result := (l - qa) / da
    else result := Inf;
  end;

  function occluded(ox, oy, oz, dx, dy, dz: Float): Boolean;
  const
    CB = 8;
  begin
    var t := vox * 1.2;
    while t < reach do
    begin
      var qx := (ox + dx * t - lo[0]) * inv; var qy := (oy + dy * t - lo[1]) * inv; var qz := (oz + dz * t - lo[2]) * inv;
      if (qx < 0) or (qy < 0) or (qz < 0) then exit(false);
      var x := Trunc(qx); var y := Trunc(qy); var z := Trunc(qz);
      if (x >= dim[0]) or (y >= dim[1]) or (z >= dim[2]) then exit(false);
      var bx := x div CB; var by := y div CB; var bz := z div CB;
      if coarse[(bz * cdim[1] + by) * cdim[0] + bx] = 0 then
      begin
        var b0x := bx * CB; var b0y := by * CB; var b0z := bz * CB;
        var e := Min(exitT(qx, dx, b0x, b0x + CB), Min(exitT(qy, dy, b0y, b0y + CB), exitT(qz, dz, b0z, b0z + CB)));
        t := t + Max(e, 0) * vox + vox * 0.05;
        continue;
      end;
      var k := (z * dim[1] + y) * dim[0] + x;
      if (grid[Shr32(k, 5)] and (1 shl (k and 31))) <> 0 then exit(true);
      t := t + vox * 0.7 + t * 0.03;
    end;
    result := false;
  end;

const
  CB = 8;
begin
  vox := cfg.vox;
  lo := [Inf, Inf, Inf];
  var hi: TVec := [-Inf, -Inf, -Inf];
  for var p in pieces do
  begin
    if p.glass then continue;
    var a := p.mesh.pos;
    var i := 0;
    while i < a.Length do
    begin
      for var c := 0 to 2 do
      begin
        if a[i + c] < lo[c] then lo[c] := a[i + c];
        if a[i + c] > hi[c] then hi[c] := a[i + c];
      end;
      i := i + 3;
    end;
  end;
  lo := sub(lo, [vox * 2, vox * 2, vox * 2]);
  var size := add(sub(hi, lo), [vox * 2, vox * 2, vox * 2]);
  dim := [Floor(size[0] / vox) + 1, Floor(size[1] / vox) + 1, Floor(size[2] / vox) + 1];
  grid := TIntArray(U32(Shr32(dim[0] * dim[1] * dim[2], 5) + 1));
  cdim := [Ceil(dim[0] / CB), Ceil(dim[1] / CB), Ceil(dim[2] / CB)];
  coarse := TIntArray(U8(cdim[0] * cdim[1] * cdim[2]));
  inv := 1 / vox;
  for var p in pieces do
  begin
    if (not p.occluder) or p.glass or isStructure(p.role) then continue;
    var m := p.mesh;
    var PP := m.pos;
    var t := 0;
    while t < m.idx.Length do
    begin
      var ia := m.idx[t] * 3; var ib := m.idx[t + 1] * 3; var ic := m.idx[t + 2] * 3;
      var ax := PP[ia]; var ay := PP[ia + 1]; var az := PP[ia + 2];
      var bx := PP[ib] - ax; var by := PP[ib + 1] - ay; var bz := PP[ib + 2] - az;
      var cx := PP[ic] - ax; var cy := PP[ic + 1] - ay; var cz := PP[ic + 2] - az;
      var pattern := m.mat[m.idx[t] * 4 + 1];
      var cut := cutBy(pattern);
      var lmax := Max(Hypot3(bx, by, bz), Max(Hypot3(cx, cy, cz), Hypot3(cx - bx, cy - by, cz - bz)));
      var n := Max(Ceil(lmax / (vox * 0.5)), 1);
      for var i := 0 to n do
        for var j := 0 to n - i do
        begin
          var u := i / n; var v := j / n;
          var qx := ax + bx * u + cx * v; var qy := ay + by * u + cy * v; var qz := az + bz * u + cz * v;
          if cut and Assigned(cfg.open) and cfg.open([qx, qy, qz], pattern) then continue;
          var fx := (qx - lo[0]) * inv; var fy := (qy - lo[1]) * inv; var fz := (qz - lo[2]) * inv;
          if (fx < 0) or (fy < 0) or (fz < 0) then continue;
          var x := Trunc(fx); var y := Trunc(fy); var z := Trunc(fz);
          if (x >= dim[0]) or (y >= dim[1]) or (z >= dim[2]) then continue;
          var k := (z * dim[1] + y) * dim[0] + x;
          grid[Shr32(k, 5)] := grid[Shr32(k, 5)] or (1 shl (k and 31));
          coarse[((z div CB) * cdim[1] + (y div CB)) * cdim[0] + (x div CB)] := 1;
        end;
      t := t + 3;
    end;
  end;
  // Cosine-weighted directions about +Z.
  var rays := cfg.rays;
  var dirs: TVecArray := [];
  for var k := 0 to rays - 1 do
  begin
    var u := (k + 0.5) / rays;
    var r := Sqrt(u);
    var a := k * 2.399963;
    dirs.Add([r * Cos(a), r * Sin(a), Sqrt(1 - u)]);
  end;
  reach := cfg.reach;
  // cfg.progress(f): how far the bake is, 0..1 (by vertices), now and then.
  var total := 0; var done := 0; var told := 0;
  if Assigned(cfg.progress) then
    for var p in pieces do
      if (not p.glass) and (not isStructure(p.role)) then total := total + p.mesh.count;
  for var p in pieces do
  begin
    if p.glass then continue;
    var m := p.mesh;
    var nv := m.count;
    if isStructure(p.role) then
    begin
      // Boxed in by the skin: no light reaches it until that is torn open.
      for var i := 0 to nv - 1 do m.col[i * 4 + 3] := 0.6;
      continue;
    end;
    for var i := 0 to nv - 1 do
    begin
      var n: TVec := [m.nrm[i * 3], m.nrm[i * 3 + 1], m.nrm[i * 3 + 2]];
      if (n[0] = 0) and (n[1] = 0) and (n[2] = 0) then
      begin
        m.col[i * 4 + 3] := 1;
        continue;
      end;
      var px := m.pos[i * 3]; var py := m.pos[i * 3 + 1]; var pz := m.pos[i * 3 + 2];
      // The ray set turned a different way at every vertex, or the hits alias into blotches.
      var spin := hash(px * 71.3 + py * 113.9 + pz * 37.1) * TAU;
      var q := qMul(qArc([0.0, 0.0, 1.0], n), [0, 0, Sin(spin / 2), Cos(spin / 2)]);
      var ox := px + n[0] * vox * 1.1; var oy := py + n[1] * vox * 1.1; var oz := pz + n[2] * vox * 1.1;
      var hit := 0;
      for var d0 in dirs do
      begin
        var d := qRotate(q, d0);
        if occluded(ox, oy, oz, d[0], d[1], d[2]) then Inc(hit);
      end;
      m.col[i * 4 + 3] := 1 - hit / rays;
      if Assigned(cfg.progress) then
      begin
        Inc(done);
        if done - told >= 4096 then
        begin
          told := done;
          cfg.progress(done / total);
        end;
      end;
    end;
    if not cfg.noSmooth then smoothAo(m, vox * 1.6);
  end;
end;

end.
