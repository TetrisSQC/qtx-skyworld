unit sw.aircraft.fa18_model;

// 1:1 port of NativeJS/src/aircraft/fa18_model.js
// Port of the McDonnell Douglas F/A-18C Hornet's model: src/aircraft/fa18/mod.rs
// (everything but SPEC and the tests; SPEC is fa18_spec).
//
// Unlike the procedural types the airframe is modelled in Blender and exported
// to `fa18.bin.gz` (public/aircraft/fa18.bin.gz): one mesh per piece with the
// hinge it turns about. How the pieces move and what they are to the damage
// model is set here, by name (`PIECES`, `anim`). The cockpit inside is built
// procedurally (fa18_pit) and gets its own, finer occlusion bake. The
// exterior's vertex colours carry no occlusion: `buildFa18` bakes it like Rust.
//
// The paint is a picture too (public/aircraft/fa18_paint.jpg) projected onto
// the skin (pattern 17, `P_HORNET`) by the plane shader; the "afterburner"
// piece is the exhaust plume's shells (material 17, drawn additively).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe;

const
  // Material and pattern ids of the asset not in airframe `mat`/`pat`.
  M_PLUME = 17;
  P_HORNET = 17;
  MODEL_URL = 'aircraft/fa18.bin.gz';
  PAINT_URL = 'aircraft/fa18_paint.jpg';

type
  // One piece of the asset: its hinge and mesh.
  TFaObj = class
  public
    pivot, axis: TVec;
    angle: Float;
    mesh: TMesh;
  end;

  TPitBuildFn = procedure(b: TBuilder);

  TFa18Opts = record
    noAo: Boolean;       // JS opts.ao === false
    aoFull: Boolean;     // JS opts.aoQuality === 'full'
    pit: TPitBuildFn;    // JS opts.pit (nil: no cockpit)
  end;

// Fuselage stations: y forward (Blender frame), half width, top, height of
// the widest point, bottom, superellipse exponent.
function FUSE_ROWS: TVecArray;
// The fuselage station row at Blender station y (interpolated).
function fuseAt(y: Float): TVec;
// Fuselage at body station z: [top, height of its widest point, bottom].
function fa18Fuse(z: Float): TVec;
function W_X0: Float;
function W_X1: Float;
function W_ANH: Float;
function wingSect(x: Float): TSect;
// The pilot's eye, under the canopy's highest point.
function EYE: TVec;
// The pieces of a decompressed model file: a JS Map name -> TFaObj.
function parseModel(buf: Variant): Variant; overload;
function parseModel(buf: Variant; const what: String): Variant; overload;
// gunzip (DecompressionStream): Promise of Uint8Array.
function gunzip(bytes: Variant): Variant;
// Fetch and parse the model file: Promise of the Map.
function loadModel: Variant; overload;
function loadModel(const url: String): Variant; overload;
// How a piece moves (mod.rs `anim`).
function anim(const name: String; stow: Float): TAnim;
// Build the Hornet from the parsed asset and, if given, the cockpit builder.
function buildFa18(objs: Variant): TModel; overload;
function buildFa18(objs: Variant; const opts: TFa18Opts): TModel; overload;

implementation

var
  FFuse: TVecArray;

function FUSE_ROWS: TVecArray;
begin
  if FFuse.Length = 0 then
    FFuse := [
      VF([8.90, 0.000, -0.03, -0.03, -0.03, 2.0]),
      VF([8.65, 0.120, 0.07, -0.04, -0.15, 2.0]),
      VF([8.20, 0.240, 0.17, -0.05, -0.27, 2.0]),
      VF([7.70, 0.345, 0.28, -0.07, -0.39, 2.1]),
      VF([7.20, 0.430, 0.39, -0.08, -0.48, 2.2]),
      VF([6.50, 0.515, 0.51, -0.09, -0.56, 2.3]),
      VF([5.80, 0.575, 0.60, -0.09, -0.61, 2.4]),
      VF([5.00, 0.615, 0.65, -0.08, -0.63, 2.6]),
      VF([4.00, 0.650, 0.68, -0.06, -0.65, 2.7]),
      VF([3.00, 0.700, 0.70, -0.06, -0.67, 2.8]),
      VF([2.00, 0.800, 0.70, -0.08, -0.70, 3.0]),
      VF([1.00, 0.960, 0.68, -0.10, -0.72, 3.1]),
      VF([-0.50, 1.060, 0.64, -0.11, -0.74, 3.2]),
      VF([-2.00, 1.100, 0.60, -0.12, -0.74, 3.2]),
      VF([-3.50, 1.100, 0.55, -0.12, -0.72, 3.2]),
      VF([-5.00, 1.070, 0.48, -0.10, -0.66, 3.0]),
      VF([-6.20, 1.020, 0.40, -0.08, -0.58, 2.8]),
      VF([-7.00, 0.950, 0.33, -0.06, -0.50, 2.6]),
      VF([-7.40, 0.900, 0.28, -0.05, -0.45, 2.5])
    ];
  result := FFuse;
end;

function fuseAt(y: Float): TVec;
begin
  var f := FUSE_ROWS;
  if y >= f[0][0] then exit(f[0]);
  for var i := 0 to f.Length - 2 do
  begin
    var a := f[i]; var b := f[i + 1];
    if (a[0] >= y) and (y >= b[0]) then
    begin
      var t := (a[0] - y) / (a[0] - b[0]);
      result := [];
      for var k := 0 to a.Length - 1 do result.Add(a[k] + (b[k] - a[k]) * t);
      exit;
    end;
  end;
  result := f[f.Length - 1];
end;

function fa18Fuse(z: Float): TVec;
begin
  var r := fuseAt(-z);
  result := [r[2], r[3], r[4]];
end;

// The wing: root (inside the fuselage) and tip span stations, leading edge
// at the root, its sweep (m back per m out), chords, height, anhedral.
function W_X0: Float; begin result := 0.9; end;
function W_X1: Float; begin result := 5.75; end;
function W_LE0: Float; begin result := 1.0; end;
function W_SWEEP: Float; begin result := 0.503; end;
function W_C0: Float; begin result := 4.15; end;
function W_C1: Float; begin result := 1.65; end;
function W_Z0: Float; begin result := 0.12; end;
function W_ANH: Float; begin result := 0.052; end;
function WING_UP: TVec; begin result := normalize([W_ANH, 1, 0]); end;

function wingSect(x: Float): TSect;
begin
  x := Max(x, 0);
  var d := Max(x - W_X0, 0);
  var c := W_C0 + (W_C1 - W_C0) * Min(d / (W_X1 - W_X0), 1);
  result := sect([x, W_Z0 - W_ANH * d, -(W_LE0 - W_SWEEP * d)], c, [0.0, 0.0, 1.0], WING_UP, 1);
end;

function EYE: TVec; begin result := [0.0, 1.0, -4.55]; end;

// ---------------------------------------------------------------- the asset

function parseModel(buf: Variant): Variant;
begin
  result := parseModel(buf, 'fa18');
end;

// The pieces of a decompressed model file (mod.rs `load`): "FFAC", version 1,
// then per piece its name, pivot, axis, stow angle, vertices (13 floats:
// pos, nrm, col rgb, mat) and u32 indices.
function parseModel(buf: Variant; const what: String): Variant;
var
  dv: Variant;
  at: Integer;

  function u32: Integer;
  begin
    result := dv.getUint32(at, true);
    at := at + 4;
  end;

  function f32: Float;
  begin
    result := dv.getFloat32(at, true);
    at := at + 4;
  end;

  function v3_: TVec;
  begin
    var a := f32; var b := f32; var c := f32;
    result := [a, b, c];
  end;

begin
  var u8: Variant;
  asm @u8 = (@buf instanceof Uint8Array) ? @buf : new Uint8Array(@buf); end;
  asm @dv = new DataView((@u8).buffer, (@u8).byteOffset, (@u8).byteLength); end;
  at := 0;
  var magic: String;
  asm @magic = String.fromCharCode((@u8)[0], (@u8)[1], (@u8)[2], (@u8)[3]); end;
  at := 4;
  if magic <> 'FFAC' then JSThrow(what + ' model: not a model file');
  var version := u32;
  if (version <> 1) and (version <> 2) then JSThrow(what + ' model: unknown version ' + IntToStr(version));
  var n := u32;
  var out := NewMap;
  var tdec: Variant;
  asm @tdec = new TextDecoder(); end;
  for var k := 0 to n - 1 do
  begin
    var len := u32;
    var name: String := tdec.decode(u8.subarray(at, at + len));
    at := at + len;
    var o := TFaObj.Create;
    o.pivot := v3_;
    o.axis := v3_;
    o.angle := f32;
    var nv := u32;
    var mesh := TMesh.Create;
    for var i := 0 to nv - 1 do
    begin
      mesh.pos.Add(f32); mesh.pos.Add(f32); mesh.pos.Add(f32);
      mesh.nrm.Add(f32); mesh.nrm.Add(f32); mesh.nrm.Add(f32);
      mesh.col.Add(f32); mesh.col.Add(f32); mesh.col.Add(f32); mesh.col.Add(1.0);
      var m0 := f32; var m1 := f32; var m2 := f32; var m3 := f32;
      if version = 2 then
      begin
        mesh.uv.Add(f32); mesh.uv.Add(f32);
      end
      else
      begin
        mesh.uv.Add(0); mesh.uv.Add(0);
      end;
      mesh.mat.Add(m0); mesh.mat.Add(m1); mesh.mat.Add(m2); mesh.mat.Add(m3);
    end;
    var ni := u32;
    for var i := 0 to ni - 1 do mesh.idx.Add(u32);
    o.mesh := mesh;
    asm (@out).set(@name, @o); end;
  end;
  result := out;
end;

function gunzip(bytes: Variant): Variant;
begin
  // (the server may already have decoded it: Content-Encoding gzip)
  if (bytes[0] <> $1f) or (bytes[1] <> $8b) then exit(Resolved(bytes));
  asm
    const s = new Blob([@bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
    @result = new Response(s).arrayBuffer().then((b) => new Uint8Array(b));
  end;
end;

function loadModel: Variant;
begin
  result := loadModel(MODEL_URL);
end;

function loadModel(const url: String): Variant;
begin
  result := JFetch(url).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow('fa18 model: ' + JStr(r.status));
      result := r.arrayBuffer();
    end).then(function (ab: Variant): Variant
    begin
      result := gunzip(U8(ab));
    end).then(function (bytes: Variant): Variant
    begin
      result := parseModel(bytes);
    end);
end;

// ---------------------------------------------------------------- the pieces

type
  TPieceDef = record
    name: String;
    group: Integer;
    role: TRole;
    parent: String;   // '' = none
  end;

function pdef(const name: String; group: Integer; role: TRole; parent: String = ''): TPieceDef;
begin
  result.name := name; result.group := group; result.role := role; result.parent := parent;
end;

// Every piece: name (as in the .blend), breakable group, role, parent (listed before it).
function PIECES: array of TPieceDef;
begin
  result := [
    pdef('radome', G_PROP, Role.Other), pdef('nose section', G_ENGINE, Role.Other), pdef('fuselage', G_FUSE, Role.Other),
    pdef('tail cone', G_TAIL, Role.TailCone), pdef('spine', G_FUSE, Role.Other),
    pdef('left intake', G_FUSE, Role.Other), pdef('right intake', G_FUSE, Role.Other),
    pdef('left lex', G_FUSE, Role.Other), pdef('right lex', G_FUSE, Role.Other),
    pdef('left nozzle', G_TAIL, Role.Other), pdef('right nozzle', G_TAIL, Role.Other),
    pdef('canopy', G_ENGINE, Role.Other), pdef('canopy frame', G_ENGINE, Role.Other),
    pdef('left wing', G_LWING, Role.Other), pdef('right wing', G_RWING, Role.Other),
    pdef('left le flap', G_LWING, Role.Other), pdef('right le flap', G_RWING, Role.Other),
    pdef('left flap', G_LWING, Role.Flap(0)), pdef('right flap', G_RWING, Role.Flap(1)),
    pdef('left aileron', G_LWING, Role.Aileron(0)), pdef('right aileron', G_RWING, Role.Aileron(1)),
    pdef('left tip rail', G_LWING, Role.Other), pdef('right tip rail', G_RWING, Role.Other),
    pdef('left sidewinder', G_LWING, Role.Other), pdef('right sidewinder', G_RWING, Role.Other),
    pdef('left nav light', G_LWING, Role.Other), pdef('right nav light', G_RWING, Role.Other),
    pdef('left stabilator', G_TAIL, Role.Elevator), pdef('right stabilator', G_TAIL, Role.Elevator),
    pdef('left fin', G_TAIL, Role.Stab), pdef('right fin', G_TAIL, Role.Stab),
    pdef('left rudder', G_TAIL, Role.Rudder), pdef('right rudder', G_TAIL, Role.Rudder),
    pdef('speedbrake', G_FUSE, Role.Other), pdef('tail light', G_TAIL, Role.Other),
    pdef('nose leg', G_GEAR, Role.Gear(0)), pdef('nose fork', G_GEAR, Role.Gear(0), 'nose leg'),
    pdef('nose wheel', G_GEAR, Role.Gear(0), 'nose fork'),
    pdef('left main leg', G_GEAR, Role.Gear(1)), pdef('left main strut', G_GEAR, Role.Gear(1), 'left main leg'),
    pdef('left main wheel', G_GEAR, Role.Gear(1), 'left main strut'),
    pdef('right main leg', G_GEAR, Role.Gear(2)), pdef('right main strut', G_GEAR, Role.Gear(2), 'right main leg'),
    pdef('right main wheel', G_GEAR, Role.Gear(2), 'right main strut'),
    pdef('left nose door', G_ENGINE, Role.Other), pdef('right nose door', G_ENGINE, Role.Other),
    pdef('left strut door', G_FUSE, Role.Other), pdef('right strut door', G_FUSE, Role.Other),
    pdef('left main door', G_FUSE, Role.Other), pdef('right main door', G_FUSE, Role.Other),
    // The exhaust plume: drawn after everything else, in the transparent pass.
    pdef('afterburner', G_TAIL, Role.Other)
  ];
end;

function startsWith(const s, p: String): Boolean;
begin
  result := Truthy(Variant(s).startsWith(p));
end;

function endsWith(const s, p: String): Boolean;
begin
  result := Truthy(Variant(s).endsWith(p));
end;

// How a piece moves (mod.rs `anim`). Hinges point so that a positive angle
// puts a trailing edge down (the rudders: to the right); the gear is modelled
// down and locked, its doors open; `stow` is how far a piece turns to stow.
function anim(const name: String; stow: Float): TAnim;
begin
  var left := startsWith(name, 'left');
  var s := 1;
  if left then s := -1;
  var legK := 2;
  if startsWith(name, 'nose') then legK := 0 else if left then legK := 1;
  if endsWith(name, 'le flap') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Slats, -0.55)));
  if endsWith(name, ' flap') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Flaps, (45 * PI) / 180)));
  if endsWith(name, 'aileron') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Aileron(s), 0.40)));
  // all-moving tailplanes: together for pitch, apart to help the ailerons roll
  if endsWith(name, 'stabilator') then exit(sw.airframe.Anim.hinge2(TDrive.Make(Input.Elevator, 0.42), TDrive.Make(Input.Aileron(s), 0.10)));
  if endsWith(name, 'rudder') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Rudder, 0.52)));
  if name = 'speedbrake' then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Spoiler(0), -1.1)));
  if endsWith(name, ' leg') or endsWith(name, 'main strut') then
    exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).smooth(0.15, 0.85).offset(stow)));
  // open for the leg to pass, shut again behind it either way
  if endsWith(name, 'main door') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).pulse(0.0, 0.18, 0.88, 1.0).offset(stow)));
  // open before the legs come down, shut once they are up
  if endsWith(name, ' door') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).smooth(0.0, 0.2).offset(stow)));
  if name = 'nose fork' then exit(sw.airframe.Anim.turnSlide(TDrive.Make(Input.Steer, 1.0), TDrive.Make(Input.Compress(0), 1.0), [0.0, 1.0, 0.0]));
  if name = 'nose wheel' then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Wheel(0), -1.0)));
  if endsWith(name, 'main wheel') then exit(sw.airframe.Anim.turnSlide(TDrive.Make(Input.Wheel(legK), -1.0), TDrive.Make(Input.Compress(legK), 1.0), [0.0, 1.0, 0.0]));
  result := sw.airframe.Anim.Fixed;
end;

function getObj(objs: Variant; const name: String): TFaObj;
begin
  asm @result = (@objs).get(@name) || null; end;
end;

function buildFa18(objs: Variant): TModel;
begin
  var o: TFa18Opts;
  result := buildFa18(objs, o);
end;

function buildFa18(objs: Variant; const opts: TFa18Opts): TModel;
begin
  var ao := not opts.noAo;
  var full := opts.aoFull;
  var b := TBuilder.Create;
  var at := NewMap;
  for var pd in PIECES do
  begin
    var o := getObj(objs, pd.name);
    if o = nil then JSThrow('fa18 model has no piece called ' + JsonStringify(pd.name));
    var parent := -1;
    if pd.parent <> '' then parent := at.get(pd.parent);
    var k := b.add(pd.name, pd.group, o.mesh.clone, anim(pd.name, o.angle), o.pivot, o.axis, parent);
    b.role(k, pd.role);
    if (pd.name = 'canopy') or (pd.name = 'afterburner') then b.pieces[k].glass := true;
    at.set(pd.name, k);
  end;
  if ao then
  begin
    var cfg: TAoCfg;
    if full then cfg.vox := 0.06 else cfg.vox := 0.1;
    cfg.reach := 3.0;
    if full then cfg.rays := 24 else cfg.rays := 12;
    cfg.open := function (const q: TVec; p: Float): Boolean begin result := false; end;
    bakeAo(b.pieces, cfg);
  end;
  if Assigned(opts.pit) then
  begin
    // The cockpit gets its own, much finer bake, shut in by the nose's skin
    // and the canopy's frame; the light comes in through the glass.
    var c := TBuilder.Create;
    opts.pit(c);
    var nPit := c.pieces.Length;
    for var name in ['nose section', 'canopy frame'] do
    begin
      var k := -1;
      for var i := 0 to b.pieces.Length - 1 do if b.pieces[i].name = name then begin k := i; break; end;
      if k < 0 then continue;
      var skin := b.pieces[k].mesh.clone;
      var idx: TIntArray := [];
      var t := 0;
      while t < skin.idx.Length do
      begin
        var ok := true;
        for var q := 0 to 2 do
        begin
          var z := skin.pos[skin.idx[t + q] * 3 + 2];
          if not ((z > -6.6) and (z < -2.6)) then ok := false;
        end;
        if ok then
        begin
          idx.Add(skin.idx[t]); idx.Add(skin.idx[t + 1]); idx.Add(skin.idx[t + 2]);
        end;
        t := t + 3;
      end;
      skin.idx := idx;
      c.fixed('skin (occluder)', G_ENGINE, skin);
    end;
    if ao then
    begin
      var cfg: TAoCfg;
      if full then cfg.vox := 0.012 else cfg.vox := 0.02;
      cfg.reach := 1.6;
      if full then cfg.rays := 48 else cfg.rays := 16;
      cfg.open := function (const q: TVec; p: Float): Boolean begin result := false; end;
      bakeAo(c.pieces, cfg);
    end;
    var off := b.pieces.Length;
    for var i := 0 to nPit - 1 do
    begin
      var p := c.pieces[i];
      if p.parent >= 0 then p.parent := p.parent + off;
      b.pieces.Add(p);
    end;
  end;
  result := TModel.finish(b.pieces);
end;

end.
