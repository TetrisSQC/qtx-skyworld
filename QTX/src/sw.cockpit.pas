unit sw.cockpit;

// 1:1 port of NativeJS/src/cockpit.js
// The clickable cockpit and the view from the left seat: ports of
// `aircraft::Hotspot`/`pick`/`cockpit_controls`/`animated_hotspots`
// (src/aircraft/mod.rs), `cockpit::blockers`/`occluded`/`WheelSteps` and the
// eye part of `cockpit::Head` (src/cockpit.rs), and the C172's mouse-only
// actions and their labels (`c172::cabin::MOUSE_ACTIONS`, `action.<id>` in
// assets/locales/*.lng, here in German).
//
// A hotspot is a sphere in the body frame (a JS object): { at, r, click,
// hold, wheel }. `click`/`hold` name an action id, `wheel` an [up, down]
// pair. A hotspot does exactly what its action's key does (main `hotClick`/`hotWheel`).
// Controls [{ h, index }] and blockers [{ i, lo, hi, tri (Float32Array),
// chunks: [{ from, to, lo, hi }] }] are JS objects too.
//
// omitted from Head: the follow lag of the look, the bank tilt and the rear seat.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.spec;

type
  // Fractional trackpad motion belongs to the control it started on (cockpit::WheelSteps).
  TWheelSteps = class
  public
    target: Variant;
    fraction: Float;
    constructor Create;
    function steps(atarget: Variant; delta: Float): Integer;
  end;

  // The pilot's head: the eyes swing round the neck, and the pilot leans
  // toward a side window, forward and down at the panel, and wherever the
  // middle mouse button moves the head (`leanBy`).
  THead = class
  public
    lean: TVec;
    seat: TVec;
    adapt: Float;
    constructor Create;
    procedure leanBy(dx, dy: Float);
    procedure centerSeat;
    // The eye (body frame) looking at yaw (right +), pitch (down +), after dt
    // seconds of leaning toward it (dt >= 1: all the way). shake: head sway.
    function eye(spec: TSpec; yaw, pitch, dt: Float): TVec; overload;
    function eye(spec: TSpec; yaw, pitch, dt: Float; const shake: TVec): TVec; overload;
    // The eye's light adaptation (cockpit.rs `Head::update`), in stops over
    // the outside exposure. q: body-frame look rotation, fov in degrees, day
    // 0..1, sees(eye, dir): the type's `seesInside` (a JS function). Returns the stops.
    function adaptTo(spec: TSpec; sees: Variant; const q: TQuat; fov, aspect, day, dt: Float): Float;
  end;

// The actions only the mouse does in the C172 (cabin.rs MOUSE_ACTIONS).
function MOUSE_ACTIONS: Variant;
// `action.<id>` (assets/locales/eng.lng), in German.
function LABELS: Variant;
const
  // game.hold / game.wheel
  T_HOLD = 'halten';
  T_WHEEL = 'Mausrad:';
function tHold2(const s: String): String;
function &label(const id: String): String;
// The action a target stands for, for tests and the state shown (click, else wheel up, else hold).
function targetAction(h: Variant): Variant;
// Every action id a hotspot names.
function actionsOf(h: Variant): Variant;
// The hotspot a ray from o along d (body frame, d unit length) meets first: its index, or null.
function pick(hs: Variant; const o, d: TVec): Variant;
// The mouse targets, resolved once when loading: [{ h, index }].
function cockpitControls(spec: TSpec; const pieces: TPieceArray): Variant;
// The targets where they are with the pieces posed (pose).
function animatedHotspots(controls: Variant; const poses: array of TMat4): Variant;
// The solid cockpit pieces the mouse cannot point through (cockpit::blockers).
function blockers(const pieces: TPieceArray): Variant;
// Ray-triangle depth, double sided (cockpit::triangle_depth), or null.
function triangleDepth(const o, d: TVec; t: Variant; k: Integer): Variant;
// Is there solid cockpit geometry along the ray (body frame) nearer than depth?
function occluded(const poses: array of TMat4; bounds: Variant; const o, d: TVec; depth: Float): Boolean;
// The target the ray meets first, if no solid part is in front of it.
function pickVisible(hs: Variant; const poses: array of TMat4; bounds: Variant; const o, d: TVec): Variant;
// Body-frame look rotation for yaw (right +) and pitch (down +), as cockpit::look.
function look(yaw, pitch: Float): TQuat;
// The angle from the ray to the edge of each target in sight, nearest first,
// within `within` rad (main.rs `pad_aim_at`). [[angle, index]]
function nearTargets(hs: Variant; const o, d: TVec; within: Float): Variant;

implementation

var
  gMouse, gLabels: Variant;

function MOUSE_ACTIONS: Variant;
begin
  if not Truthy(gMouse) then
    asm
      @gMouse = Object.freeze([
        'prop_up', 'prop_down', 'cowl_open', 'cowl_close', 'brake_left', 'brake_right',
        'nav_next', 'nav_prev', 'adf_next', 'adf_prev', 'landing_lights', 'fuel_valve', 'fuel_next', 'fuel_prev',
        // The A350's (hotspots.rs cockpit_action): its FCU's V/S, speed and A/THR
        // (autopilot.js AP_ACTIONS without keys), ENG MASTER 1/2 and BAT 1/2 (the
        // sim's one fuel control and one battery master), the ENG MODE selector
        // and the EFIS range selector.
        'ap_vs', 'ap_vs_up', 'ap_vs_down', 'ap_at', 'ap_spd_up', 'ap_spd_down',
        'eng_master_1', 'eng_master_2', 'bat_1', 'bat_2', 'eng_mode', 'nd_range_up', 'nd_range_down',
      ]);
    end;
  result := gMouse;
end;

function LABELS: Variant;
begin
  if not Truthy(gLabels) then
    asm
      @gLabels = Object.freeze({
        throttle_up: 'Gas erhöhen',
        throttle_down: 'Gas verringern',
        trim_down: 'Trimmung kopflastig',
        trim_up: 'Trimmung schwanzlastig',
        brakes: 'Radbremsen',
        parking_brake: 'Parkbremse',
        flaps_down: 'Klappen eine Stufe aus',
        flaps_up: 'Klappen eine Stufe ein',
        gear: 'Fahrwerk',
        canopy: 'Kabinenhaube öffnen / schließen',
        speedbrake: 'Störklappenhebel',
        reversers: 'Schubumkehr',
        engines: 'Motor automatisch anlassen',
        master: 'Batterie-Hauptschalter',
        ignition: 'Zündung (Magnete)',
        starter: 'Anlasser',
        mixture_rich: 'Gemisch reicher',
        mixture_lean: 'Gemisch magerer',
        obs_left: 'OBS-Kurs links',
        obs_right: 'OBS-Kurs rechts',
        baro_qnh: 'Höhenmesser auf QNH',
        heading_sync: 'Kurskreisel auf Kompass',
        prop_up: 'Propellerdrehzahl erhöhen',
        prop_down: 'Propellerdrehzahl verringern',
        cowl_open: 'Kühlklappen öffnen',
        cowl_close: 'Kühlklappen schließen',
        brake_left: 'Linke Zehenbremse',
        brake_right: 'Rechte Zehenbremse',
        nav_next: 'Nächste NAV-Station',
        nav_prev: 'Vorherige NAV-Station',
        adf_next: 'Nächste ADF-Station',
        adf_prev: 'Vorherige ADF-Station',
        landing_lights: 'Landescheinwerfer',
        fuel_valve: 'Kraftstoffwahlschalter',
        fuel_next: 'Nächster Tank',
        fuel_prev: 'Vorheriger Tank',
        // (the autopilot's, autopilot.js AP_ACTIONS; the A350's FCU)
        ap: 'Autopilot ein / aus',
        ap_hdg: 'Autopilot: Kurs halten',
        ap_nav: 'Autopilot: NAV 1 folgen',
        ap_apr: 'Autopilot: ILS-Anflug',
        ap_alt: 'Autopilot: Höhe halten',
        ap_hdg_left: 'Kursmarke links',
        ap_hdg_right: 'Kursmarke rechts',
        ap_alt_down: 'Vorwahlhöhe tiefer',
        ap_alt_up: 'Vorwahlhöhe höher',
        ap_vs: 'Autopilot: Steigrate halten',
        ap_vs_up: 'Steigrate höher',
        ap_vs_down: 'Steigrate tiefer',
        ap_at: 'Autothrottle ein / aus',
        ap_spd_up: 'Sollgeschwindigkeit höher',
        ap_spd_down: 'Sollgeschwindigkeit tiefer',
        // (the A350's)
        eng_master_1: 'ENG MASTER 1',
        eng_master_2: 'ENG MASTER 2',
        bat_1: 'BAT 1',
        bat_2: 'BAT 2',
        eng_mode: 'ENG MODE (IGN START)',
        nd_range_up: 'ND-Bereich größer',
        nd_range_down: 'ND-Bereich kleiner',
      });
    end;
  result := gLabels;
end;

function tHold2(const s: String): String;
begin
  result := '  (halten: ' + s + ')';
end;

function &label(const id: String): String;
begin
  result := JStr(Coalesce(LABELS[id], id));
end;

function targetAction(h: Variant): Variant;
begin
  var w: Variant := Undefined;
  if not IsNullish(h.wheel) then w := h.wheel[0];
  result := Coalesce(Coalesce(Coalesce(h.click, w), h.hold), JNull);
end;

function actionsOf(h: Variant): Variant;
begin
  var all := Arr([h.click, h.hold]);
  var w := Coalesce(h.wheel, NewArr);
  for var i := 0 to ArrLen(w) - 1 do all.push(w[i]);
  result := NewArr;
  for var i := 0 to ArrLen(all) - 1 do if Truthy(all[i]) then result.push(all[i]);
end;

function pick(hs: Variant; const o, d: TVec): Variant;
begin
  var best: Variant := JNull;
  var bt := Inf;
  for var i := 0 to ArrLen(hs) - 1 do
  begin
    var h := hs[i];
    var c := sw.math.sub(TVec(h.at), o);
    var t := dot(c, d);
    var hr := JNum(h.r);
    if (t <= 0) or (dot(c, c) - t * t > hr * hr) then continue;
    if t < bt then
    begin
      best := i;
      bt := t;
    end;
  end;
  result := best;
end;

function cockpitControls(spec: TSpec; const pieces: TPieceArray): Variant;
begin
  var controls := NewArr;
  var hs := Coalesce(spec.hotspots, NewArr);
  for var i := 0 to ArrLen(hs) - 1 do
  begin
    var c := NewObj;
    c.h := hs[i];
    c.index := JNull;
    controls.push(c);
  end;
  for var i := 0 to pieces.Length - 1 do
  begin
    var p := pieces[i];
    if not Truthy(p.hotspot) then continue;
    var h := ObjAssign(NewObj, p.hotspot);
    h.at := add(p.pivot, TVec(p.hotspot.at));
    var c := NewObj;
    c.h := h;
    c.index := i;
    controls.push(c);
  end;
  result := controls;
end;

function animatedHotspots(controls: Variant; const poses: array of TMat4): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(controls) - 1 do
  begin
    var c := controls[i];
    if IsNullish(c.index) then result.push(c.h)
    else
    begin
      var h := ObjAssign(NewObj, c.h);
      h.at := m4Point(poses[Round(JNum(c.index))], TVec(c.h.at));
      result.push(h);
    end;
  end;
end;

// ---------------------------------------------------------------- occlusion

const
  CHUNK = 64;

function isBlockerName(const n: String): Boolean;
begin
  var names: TStrArray := ['cabin', 'yoke', 'pedal', 'cockpit tub', 'ejection seat', 'rear ejection seat', 'instrument panel',
    'consoles', 'stick', 'flight deck panels', 'flight deck furnishings', 'pedestal', 'crew seats', 'control column'];
  for var x in names do if x = n then exit(true);
  result := false;
end;

function v3Of(a, b, c: Float): Variant;
begin
  result := Arr([a, b, c]);
end;

function blockers(const pieces: TPieceArray): Variant;
begin
  var &out := NewArr;
  for var i := 0 to pieces.Length - 1 do
  begin
    var p := pieces[i];
    if p.glass then continue;
    if not (Truthy(p.hotspot) or isBlockerName(p.name) or ((p.anim.kind <> 'fixed') and (p.group = 0))) then continue;
    var m := p.mesh;
    var tris: TFloatArray := [];
    var t := 0;
    while t < m.idx.Length do
    begin
      if m.mat[m.idx[t] * 4 + 1] = pat.LINING then
      begin
        t := t + 3;
        continue;
      end;
      for var q := 0 to 2 do
      begin
        var v := m.idx[t + q] * 3;
        tris.Add(m.pos[v]); tris.Add(m.pos[v + 1]); tris.Add(m.pos[v + 2]);
      end;
      t := t + 3;
    end;
    if tris.Length = 0 then continue;
    var tv: Variant;
    asm @tv = @tris; end;
    var tri := F32(tv);
    var n := ArrLen(tri) div 9;
    var chunks := NewArr;
    var lo: TFloatArray := [Inf, Inf, Inf]; var hi: TFloatArray := [-Inf, -Inf, -Inf];
    var c := 0;
    while c < n do
    begin
      var cl: TFloatArray := [Inf, Inf, Inf]; var ch: TFloatArray := [-Inf, -Inf, -Inf];
      var en := Min(n, c + CHUNK);
      var k := c * 9;
      while k < en * 9 do
      begin
        for var a := 0 to 2 do
        begin
          var x := JNum(tri[k + a]);
          if x < cl[a] then cl[a] := x;
          if x > ch[a] then ch[a] := x;
        end;
        k := k + 3;
      end;
      for var a := 0 to 2 do
      begin
        lo[a] := Min(lo[a], cl[a]);
        hi[a] := Max(hi[a], ch[a]);
      end;
      var ck := NewObj;
      ck.from := c; ck.&to := en; ck.lo := cl; ck.hi := ch;
      chunks.push(ck);
      c := c + CHUNK;
    end;
    var b := NewObj;
    b.i := i; b.lo := lo; b.hi := hi; b.tri := tri; b.chunks := chunks;
    &out.push(b);
  end;
  result := &out;
end;

// Does the ray enter the box [lo, hi] before `far`?
function slab(const o, d, lo, hi: TVec; far: Float): Boolean;
begin
  var near: Float := 0;
  for var a := 0 to 2 do
  begin
    if Abs(d[a]) < 1e-8 then
    begin
      if (o[a] < lo[a]) or (o[a] > hi[a]) then exit(false);
    end else
    begin
      var t0 := (lo[a] - o[a]) / d[a]; var t1 := (hi[a] - o[a]) / d[a];
      near := Max(near, Min(t0, t1));
      far := Min(far, Max(t0, t1));
    end;
  end;
  result := near <= far;
end;

function triangleDepth(const o, d: TVec; t: Variant; k: Integer): Variant;
begin
  var ax := JNum(t[k]); var ay := JNum(t[k + 1]); var az := JNum(t[k + 2]);
  var e1x := JNum(t[k + 3]) - ax; var e1y := JNum(t[k + 4]) - ay; var e1z := JNum(t[k + 5]) - az;
  var e2x := JNum(t[k + 6]) - ax; var e2y := JNum(t[k + 7]) - ay; var e2z := JNum(t[k + 8]) - az;
  var hx := d[1] * e2z - d[2] * e2y; var hy := d[2] * e2x - d[0] * e2z; var hz := d[0] * e2y - d[1] * e2x;
  var det := e1x * hx + e1y * hy + e1z * hz;
  if Abs(det) < 1e-8 then exit(JNull);
  var sx := o[0] - ax; var sy := o[1] - ay; var sz := o[2] - az;
  var u := (sx * hx + sy * hy + sz * hz) / det;
  if (u < 0) or (u > 1) then exit(JNull);
  var qx := sy * e1z - sz * e1y; var qy := sz * e1x - sx * e1z; var qz := sx * e1y - sy * e1x;
  var v := (d[0] * qx + d[1] * qy + d[2] * qz) / det;
  if (v < 0) or (u + v > 1) then exit(JNull);
  var tt := (e2x * qx + e2y * qy + e2z * qz) / det;
  if tt > 0.001 then result := tt else result := JNull;
end;

function occluded(const poses: array of TMat4; bounds: Variant; const o, d: TVec; depth: Float): Boolean;
begin
  for var bi := 0 to ArrLen(bounds) - 1 do
  begin
    var b := bounds[bi];
    var inv := m4Invert(poses[Round(JNum(b.i))]);
    var lo := m4Point(inv, o); var ld := m4Vector(inv, d);
    if not slab(lo, ld, TVec(b.lo), TVec(b.hi), depth) then continue;
    var chunks := b.chunks;
    for var ci := 0 to ArrLen(chunks) - 1 do
    begin
      var c := chunks[ci];
      if not slab(lo, ld, TVec(c.lo), TVec(c.hi), depth) then continue;
      var tri := b.tri;
      for var k := Round(JNum(c.from)) to Round(JNum(c.&to)) - 1 do
      begin
        var t := triangleDepth(lo, ld, tri, k * 9);
        if (not SameValue(t, JNull)) and (JNum(t) < depth) then exit(true);
      end;
    end;
  end;
  result := false;
end;

function pickVisible(hs: Variant; const poses: array of TMat4; bounds: Variant; const o, d: TVec): Variant;
begin
  var i := pick(hs, o, d);
  if SameValue(i, JNull) then exit(JNull);
  var h := hs[i];
  var depth := dot(sw.math.sub(TVec(h.at), o), d) - JNum(h.r) - 0.005;
  if occluded(poses, bounds, o, d, depth) then result := JNull else result := i;
end;

{ TWheelSteps }

constructor TWheelSteps.Create;
begin
  target := JNull;
  fraction := 0;
end;

function TWheelSteps.steps(atarget: Variant; delta: Float): Integer;
begin
  if not SameValue(target, atarget) then
  begin
    fraction := 0;
    target := atarget;
  end;
  fraction := fraction + delta;
  var s := MathTrunc(fraction);
  fraction := fraction - s;
  result := Round(s);
end;

// ---------------------------------------------------------------- the head

// The joint the head turns on, from the eye (body frame, m).
function NECK: TVec; begin result := [0.0, -0.075, 0.085]; end;

function smooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function look(yaw, pitch: Float): TQuat;
begin
  result := qMul(qRotY(-yaw), qRotX(-pitch));
end;

constructor THead.Create;
begin
  lean := [0.0, 0.0, 0.0];
  seat := [0.0, 0.0];
  adapt := 0.55;
end;

procedure THead.leanBy(dx, dy: Float);
begin
  seat := [Min(Max(seat[0] + dx, -0.17), 0.17), Min(Max(seat[1] + dy, -0.4), 0.06)];
end;

procedure THead.centerSeat;
begin
  seat := [0.0, 0.0];
end;

function THead.eye(spec: TSpec; yaw, pitch, dt: Float): TVec;
begin
  result := eye(spec, yaw, pitch, dt, [0.0, 0.0, 0.0]);
end;

function THead.eye(spec: TSpec; yaw, pitch, dt: Float; const shake: TVec): TVec;
begin
  var tau := 2 * PI;
  var y := FMod(FMod(yaw, tau) + tau, tau);
  if y > PI then y := y - tau;
  var side := smooth(0.9, 1.8, Abs(y));
  var back := smooth(1.9, 2.7, Abs(y));
  var down := smooth(0.3, 0.9, pitch) * (1 - side * 0.5);
  var upl := smooth(-0.25, -0.7, pitch);
  var ln: TVec;
  if y < 0 then ln := add(scale([-0.06, 0.0, -0.04], side), scale([0.04, 0.01, 0.06], back))
  else ln := add(scale([0.1, -0.01, -0.05], side), scale([0.03, 0.01, 0.07], back));
  ln := add(ln, add(scale([0.0, -0.04, -0.07], down), scale([0.0, -0.01, 0.04], upl)));
  var r := 1 - Exp(-7 * dt);
  lean := add(lean, scale(sw.math.sub(ln, lean), r));
  var offset: TVec := [seat[0], seat[1], Min(seat[1], 0) * 0.35];
  var q := look(yaw, pitch);
  result := sw.math.sub(add(add(add(add(TVec(spec.eye), shake), lean), offset), NECK), qRotate(q, NECK));
end;

// For each look direction from the seat, how much of it lands inside the
// cabin (cockpit.rs `table`, `lookup`): 96 x 48 over yaw and pitch.
const
  LW = 96;
  LH = 48;

var
  gTables: Variant;

function dirOf(yaw, pitch: Float): TVec;
begin
  result := [Cos(pitch) * Sin(yaw), -Sin(pitch), -Cos(pitch) * Cos(yaw)];
end;

function insideTable(spec: TSpec; sees: Variant): Variant;
begin
  if not Truthy(gTables) then gTables := NewMap;
  var t := gTables.get(spec);
  if Truthy(t) then exit(t);
  t := F32(LW * LH);
  var offs: TFloatArray := [0.25, 0.25, 0.75, 0.25, 0.25, 0.75, 0.75, 0.75];
  for var j := 0 to LH - 1 do
    for var i := 0 to LW - 1 do
    begin
      var n := 0;
      for var s := 0 to 3 do
      begin
        var a := offs[2 * s]; var b := offs[2 * s + 1];
        var yaw := ((i + a) / LW - 0.5) * 2 * PI;
        var pitch := ((j + b) / LH - 0.5) * PI;
        if Truthy(CallFn(sees, spec.eye, dirOf(yaw, pitch))) then n := n + 1;
      end;
      t[j * LW + i] := n / 4;
    end;
  gTables.set(spec, t);
  result := t;
end;

function lookupInside(t: Variant; const d: TVec): Float;
begin
  var yaw := ArcTan2(d[0], -d[2]);
  var pitch := ArcSin(Min(Max(-d[1], -1), 1));
  var tau := 2 * PI;
  var u := (yaw / tau + 0.5) * LW - 0.5;
  u := FMod(FMod(u, LW) + LW, LW);
  var v := Min(Max((pitch / PI + 0.5) * LH - 0.5, 0), LH - RT(1.001));
  var i0 := Floor(u); var j0 := Floor(v);
  var fu := u - i0; var fv := v - j0;
  var atf := function (i, j: Integer): Float
    begin
      result := JNum(t[Min(j, LH - 1) * LW + (i mod LW)]);
    end;
  var a := atf(i0, j0) + (atf(i0 + 1, j0) - atf(i0, j0)) * fu;
  var b := atf(i0, j0 + 1) + (atf(i0 + 1, j0 + 1) - atf(i0, j0 + 1)) * fu;
  result := a + (b - a) * fv;
end;

function THead.adaptTo(spec: TSpec; sees: Variant; const q: TQuat; fov, aspect, day, dt: Float): Float;
begin
  var t := insideTable(spec, sees);
  var ty := Tan((fov * PI) / 360); var tx := ty * aspect;
  var sum: Float := 0; var wsum: Float := 0;
  for var j := 0 to 6 do
    for var i := 0 to 8 do
    begin
      var sx := i / 4 - 1; var sy := j / 3 - 1;
      var d := normalize(qRotate(q, [sx * tx * 0.9, sy * ty * 0.9, -1]));
      var w := 1 - 0.6 * (sx * sx + sy * sy) * 0.5;
      sum := sum + w * lookupInside(t, d);
      wsum := wsum + w;
    end;
  var inside := sum / wsum;
  var want := (inside * 1.3 - 0.12) * (0.45 + 0.55 * day);
  // opening up for the dark takes longer than stopping down for the light
  var rate: Float := 3.5;
  if want > adapt then rate := 1.4;
  adapt := adapt + (want - adapt) * (1 - Exp(-rate * dt));
  result := adapt;
end;

function nearTargets(hs: Variant; const o, d: TVec; within: Float): Variant;
begin
  var &out := NewArr;
  for var i := 0 to ArrLen(hs) - 1 do
  begin
    var h := hs[i];
    var c := sw.math.sub(TVec(h.at), o);
    var l := vlength(c);
    var hr := JNum(h.r);
    if (l > hr) and (dot(c, d) > 0) then
    begin
      var a := ArcCos(Min(Max(dot(normalize(c), d), -1), 1)) - ArcSin(hr / l);
      if a < within then &out.push(Arr([a, i]));
    end;
  end;
  result := &out.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
end;

end.
