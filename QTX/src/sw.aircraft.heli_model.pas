unit sw.aircraft.heli_model;

// 1:1 port of NativeJS/src/aircraft/heli_model.js
// The light helicopter's model, built in the browser like the Robin's: a
// fictional two-seat piston helicopter of the kind flight schools fly (the
// layout of a Robinson R22 class machine: a glass bubble cabin, the engine
// and transmission behind the seats under the mast, a tubular tail boom with
// a two-blade tail rotor, skids). It is no real type; its sizes are those of
// that class (rotor 7.7 m across, 8.8 m long overall, 2.7 m high).
//
// Body frame: +x right, +y up, -z forward, origin under the mast at about the
// centre of gravity. Pieces: the cabin shell and bubble, the boom, fin and
// stabiliser, the skids, the mast and main rotor (spinning with the rotor's
// angle, Input.Prop; a disc when fast), the tail rotor (six times as fast),
// and inside two seats, the instrument pod with the shared gauges
// (render/instruments.js), the cyclic, the collective and the pedals.
// (The float constants are functions: DWS folds constant arithmetic to 15 digits.)

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.c172_model;

// the bottom of the skids (m)
function SKID_Y: Float;
function SKID_X: Float;
// the main rotor's hub and radius, the tail rotor's hub and radius (m)
function HUB: TVec;
function ROTOR_R: Float;
function TAIL_HUB: TVec;
function TAIL_R: Float;
function FLOOR_Y: Float;
// the pilot's eye: the right seat, as in the class it follows
function EYE: TVec;
// the cabin's size along it: [half width, half height, centre height] at station z
function cabin(z: Float): TVec;
// The gauges on the pod: (instrument, x, y, face radius).
function GAUGES: TVecArray;
function buildHeli: TModel;
// The cockpit's see-through test (kit.seesInside): from the eye along d (body
// frame), does the view meet the inside first (floor, pod, the shell under and
// behind the bubble) rather than the outside through the glass?
function seesInside(const eye, d: TVec): Boolean;

implementation

function SKID_Y: Float; begin result := -1.0; end;
function SKID_X: Float; begin result := 0.95; end;
function HUB: TVec; begin result := [0.0, 1.65, 0.0]; end;
function ROTOR_R: Float; begin result := 3.83; end;
function TAIL_HUB: TVec; begin result := [0.17, 0.72, 4.75]; end;
function TAIL_R: Float; begin result := 0.53; end;
// the cabin: nose and rear stations (m), where the glass ends behind, the floor
function ZN: Float; begin result := -1.45; end;
function ZR: Float; begin result := 0.45; end;
function Z_GLASS: Float; begin result := -0.15; end;
function FLOOR_Y: Float; begin result := -0.5; end;
// the instrument pod's face (the gauges look aft at the pilot from here)
function POD_Z: Float; begin result := -0.98; end;
function EYE: TVec; begin result := [0.27, 0.36, -0.32]; end;
// the angle above which the bubble is glass (just under the horizontal)
function TH0: Float; begin result := -0.22; end;

function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function ZERO3: TVec; begin result := [0.0, 0.0, 0.0]; end;

function hot(const at: TVec; r: Float; click, hold, wheel: Variant): Variant;
begin
  result := NewObj;
  result.at := at;
  result.r := r;
  result.click := Coalesce(click, JNull);
  result.hold := Coalesce(hold, JNull);
  result.wheel := Coalesce(wheel, JNull);
end;

function PAINT: TMat; begin result := PAINT_WHITE.pat(pat.FUSE); end;
function SEAT: TMat; begin result := mt(mat.FABRIC, 0.08, 0.075, 0.07).pat(pat.SEAT); end;
function PANEL: TMat; begin result := mt(mat.PLASTIC, 0.035, 0.036, 0.038); end;
function FACE: TMat; begin result := mt(mat.GAUGE, 0, 0, 0); end;
function GLASS: TMat; begin result := mt(mat.GLASS, 0, 0, 0); end;

function cabin(z: Float): TVec;
begin
  var t := Min(Max((z - ZN) / (ZR - ZN), 0), 1);
  var a := Min(t / 0.5, 1);
  var s := Sqrt(Max(1 - Pow(1 - a, 2.2), 0)) * (1 - 0.3 * Pow(Max((t - 0.7) / 0.3, 0), 2));
  result := [0.57 * s + 0.02, 0.72 * s + 0.02, 0.06 + 0.1 * t];
end;

function ring(z, th: Float): TVec;
begin
  var c := cabin(z);
  result := [c[0] * Cos(th), c[2] + c[1] * Sin(th), z];
end;

function GAUGES: TVecArray;
begin
  result := [
    V4(gauge.ASI, 0.08, 0.1, 0.034),
    V4(gauge.AI, 0.17, 0.1, 0.034),
    V4(gauge.ALT, 0.26, 0.1, 0.034),
    V4(gauge.TACH, 0.08, 0.015, 0.034),
    V4(gauge.VSI, 0.17, 0.015, 0.034),
    V4(gauge.HI, 0.26, 0.015, 0.034),
    V4(gauge.FUEL_L, -0.06, 0.08, 0.022),
    V4(gauge.OIL_T, -0.06, 0.03, 0.022),
    V4(gauge.CLOCK, -0.12, 0.08, 0.022),
    V4(gauge.AMPS, -0.12, 0.03, 0.022)];
end;

// The cabin: the lower shell and the rear, the glass bubble over the front, the engine cowl behind.
procedure shell(b: TBuilder);
begin
  var m := TMesh.Create;
  var nz := 36;
  // the lower shell under the bubble, then all round behind it
  m.patch(PAINT, 28, nz, false, function (u, v: Float): TSP
    begin
      var z := ZN + (Z_GLASS - ZN) * v;
      var th := PI - TH0 + (PI + 2 * TH0) * u;
      result := SP(ring(z, th), [u, z], 0);
    end);
  m.patch(PAINT, 48, 14, false, function (u, v: Float): TSP
    begin
      var z := Z_GLASS + (ZR - Z_GLASS) * v;
      result := SP(ring(z, 2 * PI * u), [u, z], 0);
    end);
  // closing in behind to the boom
  m.patch(PAINT, 48, 6, false, function (u, v: Float): TSP
    begin
      var a := ring(ZR, 2 * PI * u);
      var boom: TVec := [0.17 * Cos(2 * PI * u), 0.36 + 0.17 * Sin(2 * PI * u), ZR + 0.42];
      var k := v * v * (3 - 2 * v);
      result := SP(add(scale(a, 1 - k), scale(boom, k)), [u, v], 0);
    end);
  // the engine and transmission cowl behind the seats, under the mast
  m.rbox(PAINT, [0, 0.86, 0.22], [0.34, 0.2, 0.48], 0.12, Q_ID);
  m.rbox(GREY, [0, 0.72, 0.62], [0.3, 0.18, 0.12], 0.05, Q_ID);
  b.fixed('cabin', G_FUSE, m);
  // the bubble: over the front, from just under the horizontal, a little proud of the shell's line
  var g := TMesh.Create;
  g.patch(GLASS, 32, nz, true, function (u, v: Float): TSP
    begin
      var z := ZN + (Z_GLASS - ZN) * v;
      var th := TH0 + (PI - 2 * TH0) * u;
      result := SP(ring(z, th), [u, z], 0);
    end);
  var k := b.fixed('bubble', G_FUSE, g);
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
  // the frame: a bow over the top where the glass ends, and the doors' posts
  var f := TMesh.Create;
  var bow: TVecArray := [];
  for var i := 0 to 16 do bow.Add(ring(Z_GLASS, TH0 + ((PI - 2 * TH0) * i) / 16));
  f.tube(PAINT, bow, lambda (t: Float): Float => 0.022, 8, true);
  var post: TVecArray := [];
  for var i := 0 to 12 do post.Add(add(ring(ZN + (Z_GLASS - ZN) * RT(i / 12), PI / 2), [0, 0.012, 0]));
  f.tube(PAINT, post, lambda (t: Float): Float => 0.014, 8, true);
  b.fixed('cabin frame', G_FUSE, f);
end;

// The tail boom, the fin and the stabiliser, with the beacon on the fin and the nav lights at the stabiliser's tips.
procedure tail(b: TBuilder);
begin
  var m := TMesh.Create;
  var pts: TVecArray := [];
  for var i := 0 to 10 do pts.Add([0, 0.36 + 0.26 * RT(i / 10), ZR + 0.3 + (4.85 - ZR - 0.3) * RT(i / 10)]);
  m.tube(PAINT, pts, lambda (t: Float): Float => 0.17 - 0.1 * t, 16, true);
  // the fin above and below the boom's end, swept back
  m.rbox(PAINT.pat(pat.TAIL), [0, 1.0, 4.82], [0.018, 0.34, 0.16], 0.012, Q_ID);
  m.rbox(PAINT.pat(pat.TAIL), [0, 0.32, 4.86], [0.016, 0.24, 0.12], 0.01, Q_ID);
  // the horizontal stabiliser
  m.rbox(PAINT.pat(pat.TAIL), [0, 0.6, 4.3], [0.46, 0.014, 0.13], 0.01, Q_ID);
  // the tail rotor gearbox and its guard
  m.rbox(GREY, [0.06, 0.72, 4.75], [0.07, 0.07, 0.09], 0.03, Q_ID);
  m.tube(STEEL, [v3(0, 0.08, 4.62), v3(0, 0.0, 4.85), v3(0, 0.1, 5.05)], lambda (t: Float): Float => 0.012, 8, true);
  m.lathe(mt(mat.LAMP, 0.9, 0.06, 0.03).x(lamp.BEACON), [0, 1.34, 4.84], YV, [V2(0.02, 0), V2(0.02, 0.014), V2(0.014, 0.03), V2(0, 0.034)], 14, true);
  m.lathe(mt(mat.LAMP, 0.1, 0.9, 0.2).x(lamp.NAV_GREEN), [0.47, 0.6, 4.3], XV, [V2(0.016, 0), V2(0.016, 0.01), V2(0.01, 0.022), V2(0, 0.026)], 12, true);
  m.lathe(mt(mat.LAMP, 0.9, 0.1, 0.05).x(lamp.NAV_RED), [-0.47, 0.6, 4.3], [-1.0, 0.0, 0.0], [V2(0.016, 0), V2(0.016, 0.01), V2(0.01, 0.022), V2(0, 0.026)], 12, true);
  m.lathe(mt(mat.LAMP, 0.9, 0.9, 0.9).x(lamp.TAIL), [0, 0.6, 5.02], ZV, [V2(0.014, 0), V2(0.014, 0.01), V2(0, 0.016)], 12, true);
  var k := b.fixed('tail boom', G_TAIL, m);
  b.role(k, Role.TailCone);
end;

// The skids: two tubes turned up in front, on two arched cross tubes up to the belly; the landing light under the nose.
procedure skids(b: TBuilder);
begin
  var m := TMesh.Create;
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var pts: TVecArray := [];
    for var i := 0 to 12 do
    begin
      var z := -1.25 + 2.45 * RT(i / 12);
      var up: Float := 0;
      if z < -0.95 then up := Pow((-0.95 - z) / 0.3, 2) * 0.16;
      pts.Add([sx * SKID_X, SKID_Y + 0.025 + up, z]);
    end;
    m.tube(ALU, pts, lambda (t: Float): Float => 0.025, 10, true);
  end;
  var zs: TVec := [-0.75, 0.55];
  for var z in zs do
  begin
    var arc: TVecArray := [];
    for var i := 0 to 14 do
    begin
      var x := -SKID_X + (2 * SKID_X * i) / 14;
      var k := 1 - Pow(x / SKID_X, 2);
      arc.Add([x, SKID_Y + 0.03 + 0.42 * Sqrt(Max(k, 0)), z]);
    end;
    m.tube(ALU, arc, lambda (t: Float): Float => 0.03, 10, true);
  end;
  m.disc(mt(mat.LAMP, 0.95, 0.92, 0.85).x(lamp.LANDING), [0, -0.52, -1.18], normalize([0.0, -0.3, -1.0]), YV, 0.045, 18);
  var k := b.fixed('skids', G_GEAR, m);
  b.role(k, Role.Gear(0));
end;

// The mast and the two-blade main rotor (a disc when it turns fast), the tail rotor at the boom's end.
procedure rotors(b: TBuilder);
begin
  var mast := TMesh.Create;
  mast.tube(STEEL, [v3(0, 1.0, 0), v3(0, HUB[1] - 0.05, 0)], lambda (t: Float): Float => 0.05, 12, true);
  mast.rbox(GREY, sub(HUB, [0, 0.12, 0]), [0.14, 0.05, 0.14], 0.03, Q_ID);
  b.fixed('mast', G_ENGINE, mast);
  var blade := mt(mat.PROP, 0.06, 0.06, 0.065);
  var rot := TMesh.Create;
  rot.rbox(GREY, HUB, [0.22, 0.05, 0.09], 0.03, Q_ID);
  rot.lathe(STEEL, add(HUB, [0, 0.04, 0]), YV, [V2(0.06, 0), V2(0.06, 0.05), V2(0.03, 0.09), V2(0, 0.1)], 14, true);
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    rot.rbox(blade, add(HUB, [sx * RT(0.2 + ROTOR_R) * 0.5, 0, 0]), [(ROTOR_R - 0.2) * 0.5, 0.016, 0.09], 0.012, Q_ID);
    rot.rbox(mt(mat.PAINT, 0.9, 0.85, 0.1), add(HUB, [sx * (ROTOR_R - 0.12), 0.001, 0]), [0.12, 0.017, 0.091], 0.01, Q_ID);
  end;
  // (anticlockwise seen from above, as the physics has it)
  var spin := Anim.hinge(TDrive.Make(Input.Prop, 1));
  var k := b.add('main rotor', G_PROP, rot, spin, HUB, YV, -1);
  b.role(k, Role.Prop);
  b.pieces[k].vis := Vis_SlowProp;
  b.pieces[k].occluder := false;
  var disc := TMesh.Create;
  disc.disc(mt(mat.PROPDISC, 0.1, 0.1, 0.1), add(HUB, [0, 0.005, 0]), YV, XV, ROTOR_R, 72);
  k := b.add('main rotor disc', G_PROP, disc, spin, HUB, YV, -1);
  b.role(k, Role.Prop);
  b.pieces[k].vis := Vis_FastProp;
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
  // the tail rotor, on the right of the boom, turning about the x axis
  var tr := TMesh.Create;
  tr.rbox(GREY, TAIL_HUB, [0.03, 0.04, 0.04], 0.015, Q_ID);
  for var s in sxs do tr.rbox(blade, add(TAIL_HUB, [0.02, s * RT(0.05 + TAIL_R) * 0.5, 0]), [0.008, (TAIL_R - 0.05) * 0.5, 0.045], 0.005, Q_ID);
  var tspin := Anim.hinge(TDrive.Make(Input.Prop, 6.1));
  k := b.add('tail rotor', G_PROP, tr, tspin, TAIL_HUB, XV, -1);
  b.pieces[k].vis := Vis_SlowProp;
  b.pieces[k].occluder := false;
  var td := TMesh.Create;
  td.disc(mt(mat.PROPDISC, 0.1, 0.1, 0.1), add(TAIL_HUB, [0.025, 0, 0]), XV, YV, TAIL_R, 40);
  k := b.add('tail rotor disc', G_PROP, td, tspin, TAIL_HUB, XV, -1);
  b.pieces[k].vis := Vis_FastProp;
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
end;

// a switch on the pod's lower edge (JS sw)
procedure podSwitch(b: TBuilder; const name: String; x: Float; inp: TInput; click, hold: Variant);
begin
  var s := TMesh.Create;
  s.rbox(BLACK, [x, -0.045, POD_Z + 0.004], [0.012, 0.012, 0.004], 0.002, Q_ID);
  s.tube(STEEL, [v3(x, -0.045, POD_Z + 0.006), v3(x, -0.045, POD_Z + 0.03)], lambda (t: Float): Float => 0.003, 6, true);
  var pv: TVec := [x, -0.045, POD_Z + 0.006];
  var an: TAnim;
  if inp <> nil then an := Anim.hinge(TDrive.Make(inp, -0.6).offset(0.3)) else an := Anim.Fixed;
  var k := b.add(name, G_ENGINE, s, an, pv, XV, -1);
  b.pieces[k].hotspot := hot([0, 0, 0.022], 0.012, click, hold, JNull);
end;

// The cabin inside: floor, two seats, the pod with the gauges and switches, the cyclic, the collective, the pedals.
procedure inside(b: TBuilder);
begin
  var m := TMesh.Create;
  m.rbox(mt(mat.FABRIC, 0.05, 0.05, 0.055).pat(pat.CARPET), [0, FLOOR_Y - 0.02, -0.55], [0.48, 0.02, 0.75], 0.01, Q_ID);
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    m.rbox(SEAT, [sx * 0.27, FLOOR_Y + 0.22, -0.12], [0.2, 0.06, 0.22], 0.04, Q_ID);
    m.rbox(SEAT, [sx * 0.27, FLOOR_Y + 0.6, 0.12], [0.2, 0.34, 0.05], 0.04, Q_ID);
    m.rbox(mt(mat.FABRIC, 0.05, 0.055, 0.065), [sx * 0.27, FLOOR_Y + 0.05, -0.12], [0.2, 0.14, 0.2], 0.02, Q_ID);
  end;
  // the pod: a console on a post between the seats' feet, its face turned to the crew
  m.tube(PANEL, [v3(0, FLOOR_Y, -0.9), v3(0, -0.05, -1.02)], lambda (t: Float): Float => 0.07, 10, true);
  m.rbox(PANEL, [0.06, 0.06, POD_Z - 0.06], [0.28, 0.12, 0.06], 0.03, Q_ID);
  var gs := GAUGES;
  for var i := 0 to gs.Length - 1 do
  begin
    var g := gs[i];
    var x := g[1]; var y := g[2]; var r := g[3];
    var c: TVec := [x, y, POD_Z + 0.0005];
    m.disc(FACE.x(g[0]), c, ZV, YV, r, 36);
    m.lathe(BLACK, c, ZV, [V2(r, 0), V2(r, 0.008), V2(r + 0.004, 0.01), V2(r + 0.006, 0.008)], 36, false);
    m.screw(SCREW_BLACK, [x + r * 0.95, y + r * 0.95, POD_Z + 0.001], ZV, 0.002, i);
  end;
  b.fixed('cabin inside', G_FUSE, m);
  // switches along the pod's lower edge: master, magnetos, the starter button, the rotor brake
  podSwitch(b, 'master switch', -0.17, Input.Master, 'master', JNull);
  podSwitch(b, 'magneto switch', -0.12, Input.Ignition, 'ignition', JNull);
  podSwitch(b, 'starter button', -0.07, nil, JNull, 'starter');
  podSwitch(b, 'rotor brake', 0.33, Input.ParkingBrake, 'parking_brake', JNull);
  // the cyclic between the seats, forward and back with the stick
  var cy := TMesh.Create;
  var base: TVec := [0, FLOOR_Y, -0.55];
  cy.tube(BLACK, [base, v3(0, -0.12, -0.5), v3(0.16, 0.0, -0.45)], lambda (t: Float): Float => 0.014, 8, true);
  cy.rbox(RUBBER, [0.16, 0.02, -0.45], [0.05, 0.016, 0.016], 0.01, Q_ID);
  b.add('cyclic', G_FUSE, cy, Anim.hinge(TDrive.Make(Input.Pitch, -0.18)), base, XV, -1);
  // the collective by the left seat, up with the lever; the throttle twist grip at its end
  var co := TMesh.Create;
  var cp: TVec := [-0.45, FLOOR_Y + 0.12, 0.0];
  co.tube(BLACK, [cp, v3(-0.45, FLOOR_Y + 0.2, -0.4)], lambda (t: Float): Float => 0.014, 8, true);
  co.lathe(RUBBER.pat(pat.KNURL), [-0.45, FLOOR_Y + 0.2, -0.4], [0.0, 0.2, -1.0], [V2(0.02, 0), V2(0.02, 0.09), V2(0, 0.1)], 12, true);
  var ck := b.add('collective', G_FUSE, co, Anim.hinge(TDrive.Make(Input.Throttle, 0.3)), cp, XV, -1);
  b.pieces[ck].hotspot := hot([0, 0.09, -0.44], 0.035, JNull, JNull, Arr(['throttle_up', 'throttle_down']));
  // the mixture knob on the pod
  var mx := TMesh.Create;
  mx.lathe(mt(mat.PLASTIC, 0.6, 0.05, 0.04), [0.33, 0.13, POD_Z], ZV, [V2(0.009, 0), V2(0.009, 0.012), V2(0, 0.014)], 12, true);
  var mk := b.add('mixture', G_ENGINE, mx, Anim.slide(TDrive.Make(Input.Mixture, 0.02).offset(-0.02), ZV), ZERO3, ZV, -1);
  b.pieces[mk].hotspot := hot([0.33, 0.13, POD_Z + 0.012], 0.014, JNull, JNull, Arr(['mixture_rich', 'mixture_lean']));
  // the pedals
  for var s in sxs do
  begin
    var pd := TMesh.Create;
    var pv: TVec := [0.27 + s * 0.09, FLOOR_Y + 0.12, -1.15];
    pd.rbox(BLACK, add(pv, [0, -0.06, 0.02]), [0.035, 0.06, 0.01], 0.006, Q_ID);
    b.add('pedal', G_FUSE, pd, Anim.hinge(TDrive.Make(Input.Yaw, s * 0.12)), pv, XV, -1);
  end;
end;

function buildHeli: TModel;
begin
  var b := TBuilder.Create;
  shell(b);
  tail(b);
  skids(b);
  rotors(b);
  inside(b);
  result := TModel.finish(b.pieces);
end;

function seesInside(const eye, d: TVec): Boolean;
begin
  var t := 0.02;
  while t < 3 do
  begin
    var p: TVec := [eye[0] + d[0] * t, eye[1] + d[1] * t, eye[2] + d[2] * t];
    if p[1] < FLOOR_Y + 0.01 then exit(true);
    if (p[2] < POD_Z) and (p[2] > POD_Z - 0.12) and (p[1] > -0.06) and (p[1] < 0.18) and (p[0] > -0.22) and (p[0] < 0.34) then exit(true);
    var c := cabin(p[2]);
    var w := c[0]; var h := c[1]; var cc := c[2];
    var outside := (Pow(p[0] / w, 2) + Pow((p[1] - cc) / h, 2) > 1) or (p[2] < ZN) or (p[2] > ZR);
    if outside then
    begin
      var th := ArcTan2((p[1] - cc) / h, p[0] / w);
      var glass := (p[2] <= Z_GLASS) and (th > TH0) and (th < PI - TH0);
      exit(not glass);
    end;
    t := t + 0.02;
  end;
  result := false;
end;

end.
