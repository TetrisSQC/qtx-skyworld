unit sw.autopilot;

// 1:1 port of NativeJS/src/autopilot.js
// The autopilot (port of src/autopilot.rs, and of the parts of main.rs that
// drive it: `autopilot`, `ap_toggle`, `ap_lat`, `ap_vert`, `ap_at_toggle`,
// `ap_vs_step`, `ap_spd_step`, the heading and altitude bug keys): one for
// every aircraft, as the simpler general-aviation and airliner ones work.
//
// Lateral modes hold the wings level (ROL), fly a heading (HDG), track the
// NAV 1 course, a VOR radial or a localizer (NAV), or the localizer and glide
// slope of an ILS (APR). Vertical modes hold the pitch (PIT), an altitude
// (ALT), a vertical speed (VS, capturing the preselected altitude: ALT*), or
// the glide slope (GS). An autothrottle (AT) holds an airspeed.
//
// Outer loops give a bank and a vertical speed; inner loops give the stick,
// with gains divided by the dynamic pressure relative to the aircraft's
// approach speed (the surfaces bite harder fast than slow), so one set of
// gains flies a Cessna and a 747. The pilot's own small inputs add to it; a
// firm one, the ground, a stall or an unusual attitude disconnects it.
//
// Units as in Rust: metres, m/s, radians; headings in degrees true.
// `nav` (navOf) and the step's result stay JS objects, as in the original.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.nav, sw.plane;

type
  Lat = class
  public
    const Roll = 'ROL'; const Hdg = 'HDG'; const Nav = 'NAV'; const Apr = 'APR';
  end;
  Vert = class
  public
    const Pitch = 'PIT'; const Alt = 'ALT'; const Vs = 'VS'; const Gs = 'GS';
  end;
  // Why the autopilot let go.
  Off = class
  public
    const Pilot = 'pilot'; const Ground = 'ground'; const Stall = 'stall'; const Attitude = 'attitude';
  end;

  // What the aircraft is doing, in the terms the autopilot works in (autopilot.rs `State::of`).
  TApState = record
    hdg, trk, bank, pitch, rollRate, pitchRate, alt, vs, gs, tas, ias, throttle: Float;
  end;

  TAutopilot = class
  public
    on: Boolean;
    lat: String;
    vert: String;
    // heading bug (degrees true), preselected altitude (m), vertical speed wanted in VS (m/s)
    hdg, alt, vs: Float;
    // autothrottle on, and the airspeed it holds (IAS, m/s)
    at: Boolean;
    spd: Float;
    _pitchHold: Float;
    navCap, gsCap, altCap: Boolean;
    _altHold: Float;
    slow, fast: Boolean;
    _iAoa, _iXw, _iPitch, _iThr: Float;
    // (main.rs) the last time it let go, and why: for the HUD's flashing warning
    offAt: Float;
    offWhy: Variant;
    constructor Create;
    // The altitude ALT holds (m).
    function altHold: Float;
    procedure engage(const s: TApState);
    procedure disengage;
    procedure sync(const s: TApState);
    procedure setLat(m: String; const s: TApState);
    procedure setVert(m: String; const s: TApState);
    // One step: {pitch, roll, throttleSet} or {off}.
    function step(const s: TApState; p: TPlane; nav: Variant; const pilot: TVec; dt: Float): Variant;
    // The annunciator line: [active modes], [armed ones].
    function annunciation: array of TStrArray;
    function drive(dt: Float; plane: TPlane; c: TControls; nav: Variant; now: Float = 0): Variant;
    procedure disconnect(why: String = 'pilot'; now: Float = 0);
    function toggle(plane: TPlane; now: Float = 0): String;
    function pressLat(m: String; plane: TPlane; navTuned: Boolean; now: Float = 0): Variant;
    function pressVert(m: String; plane: TPlane; now: Float = 0): Variant;
    procedure toggleAt(plane: TPlane);
    procedure stepHdg(deg: Float);
    procedure stepAlt(up: Boolean);
    procedure stepVs(up: Boolean);
    procedure stepSpd(up: Boolean);
    function hotState(const id: String): Variant;
  end;

// Most bank in HDG (degrees).
const BANK_MAX = 25;

function wrap(a: Float): Float;
function apState(p: TPlane): TApState;
// NAV 1 as the autopilot reads it ({ st, reading, obs }), or null with nothing tuned.
function navOf(radios: TRadios; const pos: TVec): Variant;
// The status lines (assets/locales game.autopilot_* in German).
function AP_TEXT: Variant;
// The autopilot's actions (bind.rs defaults).
function AP_ACTIONS: Variant;

implementation

const BANK_NAV = 20;
function VS_ALT: Float; begin result := 7.5; end;
const GS_DEG = 3;
function D2R: Float; begin result := PI / 180; end;
function FPM: Float; begin result := 196.85; end;
function KT: Float; begin result := 1.94384; end;
function FT: Float; begin result := 3.28084; end;

function wrap(a: Float): Float;
begin
  result := RemEuclid(a + 180, 360) - 180;
end;

function apState(p: TPlane): TApState;
begin
  var en := enu(p.pos);
  var e := en[0]; var n := en[1]; var u := en[2];
  var f := p.forward;
  var hdg := RemEuclid(ArcTan2(dot(f, e), dot(f, n)) / D2R, 360);
  var vs := dot(p.vel, u);
  var flat := sw.math.sub(p.vel, scale(u, vs));
  var gs := vlength(flat);
  result.hdg := hdg;
  if gs > 5 then result.trk := RemEuclid(ArcTan2(dot(flat, e), dot(flat, n)) / D2R, 360) else result.trk := hdg;
  result.bank := ArcSin(clamp(-dot(p.right, u), -1, 1));
  result.pitch := ArcSin(clamp(dot(f, u), -1, 1));
  result.rollRate := -p.omega[2];
  result.pitchRate := p.omega[0];
  result.alt := posToLla(p.pos)[2];
  result.vs := vs;
  result.gs := gs;
  result.tas := vlength(p.airspeed);
  result.ias := p.ias;
  result.throttle := p.throttle;
end;

function navOf(radios: TRadios; const pos: TVec): Variant;
begin
  if (radios = nil) or not Truthy(radios.nav) then exit(JNull);
  var st := radios.nav;
  result := NewObj;
  result.st := st;
  result.reading := navReading(st, radios.obs, pos);
  result.obs := radios.obs;
end;

var
  FApText, FApActions: Variant;

function AP_TEXT: Variant;
begin
  if IsUndef(FApText) then
  begin
    var t := NewObj;
    t.on := 'Autopilot ein';
    t.off := 'Autopilot aus';
    t.onlyInFlight := 'Der Autopilot arbeitet nur im Flug';
    t.tuneNav := 'Scharf: NAV 1 einstellen';
    t.pilot := 'Autopilot aus';
    t.ground := 'Autopilot aus: am Boden';
    t.stall := 'Autopilot aus: Strömungsabriss';
    t.attitude := 'Autopilot aus: ungewöhnliche Fluglage';
    FApText := Frozen(t);
  end;
  result := FApText;
end;

function act(key: Variant; const lbl: String): Variant;
begin
  result := NewObj;
  result.key := key;
  result.&label := lbl;
end;

function AP_ACTIONS: Variant;
begin
  if IsUndef(FApActions) then
  begin
    var a := NewObj;
    a.ap := act('F5', 'Autopilot ein / aus');
    a.ap_hdg := act('Digit7', 'Autopilot: Kurs halten');
    a.ap_nav := act('Digit8', 'Autopilot: NAV 1 folgen');
    a.ap_apr := act('Digit9', 'Autopilot: ILS-Anflug');
    a.ap_alt := act('Digit0', 'Autopilot: Höhe halten');
    a.ap_hdg_left := act('Minus', 'Kursmarke links');
    a.ap_hdg_right := act('Equal', 'Kursmarke rechts');
    a.ap_alt_down := act('Semicolon', 'Vorwahlhöhe tiefer');
    a.ap_alt_up := act('Quote', 'Vorwahlhöhe höher');
    a.ap_vs := act(JNull, 'Autopilot: Steigrate halten');
    a.ap_vs_up := act(JNull, 'Steigrate höher');
    a.ap_vs_down := act(JNull, 'Steigrate tiefer');
    a.ap_at := act(JNull, 'Autothrottle ein / aus');
    a.ap_spd_up := act(JNull, 'Sollgeschwindigkeit höher');
    a.ap_spd_down := act(JNull, 'Sollgeschwindigkeit tiefer');
    FApActions := Frozen(a);
  end;
  result := FApActions;
end;

// (inside TAutopilot the fields lat/vert/off... hide these classes)
function LAT_ROLL: String; begin result := Lat.Roll; end;
function LAT_HDG: String; begin result := Lat.Hdg; end;
function LAT_NAV: String; begin result := Lat.Nav; end;
function LAT_APR: String; begin result := Lat.Apr; end;
function VERT_PITCH: String; begin result := Vert.Pitch; end;
function VERT_ALT: String; begin result := Vert.Alt; end;
function VERT_VS: String; begin result := Vert.Vs; end;
function VERT_GS: String; begin result := Vert.Gs; end;

function offResult(const why: String): Variant;
begin
  result := NewObj;
  result.off := why;
end;

{ TAutopilot }

constructor TAutopilot.Create;
begin
  on := false;
  lat := LAT_ROLL;
  vert := VERT_PITCH;
  hdg := 0;
  alt := 0;
  vs := 0;
  at := false;
  spd := 0;
  _pitchHold := 0;
  navCap := false;
  gsCap := false;
  altCap := false;
  _altHold := 0;
  slow := false;
  fast := false;
  _iAoa := 0;
  _iXw := 0;
  _iPitch := 0;
  _iThr := 0;
  offAt := -100;
  offWhy := JNull;
end;

function TAutopilot.altHold: Float;
begin
  result := _altHold;
end;

procedure TAutopilot.engage(const s: TApState);
begin
  on := true;
  _pitchHold := s.pitch;
  _iAoa := s.pitch - ArcTan(s.vs / Max(s.gs, 1));
  _iPitch := 0;
  _iXw := 0;
  _iThr := s.throttle;
  _altHold := s.alt;
  if spd <= 0 then spd := s.ias;
end;

procedure TAutopilot.disengage;
begin
  on := false;
  at := false;
  navCap := false;
  gsCap := false;
  altCap := false;
end;

procedure TAutopilot.sync(const s: TApState);
begin
  hdg := MathRound(s.hdg);
  alt := (MathRound((s.alt * FT) / 100) * 100) / FT;
end;

procedure TAutopilot.setLat(m: String; const s: TApState);
begin
  lat := m;
  navCap := false;
  _iXw := 0;
  if m = LAT_ROLL then hdg := MathRound(s.hdg);
  if m <> LAT_APR then
  begin
    gsCap := false;
    if vert = VERT_GS then setVert(VERT_ALT, s);
  end;
end;

procedure TAutopilot.setVert(m: String; const s: TApState);
begin
  vert := m;
  altCap := false;
  if m = VERT_PITCH then _pitchHold := s.pitch
  else if m = VERT_ALT then _altHold := s.alt
  else if (m = VERT_VS) and (vs = 0) then vs := (MathRound((s.vs * FPM) / 100) * 100) / FPM;
end;

function TAutopilot.step(const s: TApState; p: TPlane; nav: Variant; const pilot: TVec; dt: Float): Variant;
begin
  if (Abs(pilot[0]) > 0.5) or (Abs(pilot[1]) > 0.5) then exit(offResult(Off.Pilot));
  if p.onGround then exit(offResult(Off.Ground));
  if p.stalled then exit(offResult(Off.Stall));
  if (Abs(s.bank) > 50 * D2R) or (Abs(s.pitch) > 30 * D2R) then exit(offResult(Off.Attitude));
  // The surfaces bite as the dynamic pressure, so as the indicated airspeed
  // squared: gains go as its inverse, against a typical indicated speed of the type's.
  var q := clamp(Pow(s.ias / Max(JNum(p.spec.approach[0]) * 1.8, 20), 2), 0.25, 8);

  // ---- lateral: a bank wanted
  var hasWant := false;
  var wantHdg: Float := 0;
  var bankMax: Float := BANK_MAX;
  var live := Truthy(nav) and Truthy(nav.reading.live);
  var isIls := false; var course: Float := 0; var cdi: Float := 0;
  if live then
  begin
    isIls := JStr(nav.st.kind) = Kind.Ils;
    if isIls then course := JNum(nav.st.course) else course := JNum(nav.obs);
    cdi := JNum(nav.reading.cdi);
  end;
  if lat = LAT_HDG then
  begin
    hasWant := true;
    wantHdg := hdg;
  end else if (lat = LAT_NAV) or (lat = LAT_APR) then
  begin
    hasWant := true;
    if live and ((lat = LAT_NAV) or isIls) then
    begin
      if (not navCap) and (Abs(cdi) < 0.8) then
      begin
        navCap := true;
        _iXw := 0;
      end;
      if navCap then
      begin
        // A track over the ground: the course, turned towards it by the
        // needle. Flying the track takes the wind's drift at once; the
        // integral only mops up what is left, slowly.
        var k: Float := 40;
        var ki: Float := 0.25;
        if isIls then begin k := 30; ki := 0.4; end;
        _iXw := clamp(_iXw + cdi * ki * dt, -10, 10);
        var wantTrk := course + clamp(cdi * k, -30, 30) + _iXw;
        wantHdg := s.hdg + wrap(wantTrk - s.trk);
        bankMax := BANK_NAV;
      end else wantHdg := hdg;
    end else
    begin
      navCap := false;
      wantHdg := hdg;
    end;
  end;
  var bankWant: Float := 0;
  if hasWant then bankWant := clamp(wrap(wantHdg - s.hdg) * 1.2, -bankMax, bankMax) * D2R;
  var roll := ((bankWant - s.bank) * 2.5 - s.rollRate * 1.2) / q;

  // ---- vertical: a vertical speed wanted
  if (lat = LAT_APR) and (not gsCap) and Truthy(nav) and (not IsNullish(nav.reading.gs)) then
  begin
    // From below as the needle centres, or from above (the slope is below: fly down to it).
    if navCap and (JNum(nav.reading.gs) < 0.3) then
    begin
      gsCap := true;
      vert := VERT_GS;
    end;
  end;
  var hasVs := false;
  var vsWant: Float := 0;
  if vert = VERT_ALT then
  begin
    hasVs := true;
    vsWant := clamp((_altHold - s.alt) * 0.12, -VS_ALT, VS_ALT);
  end else if vert = VERT_VS then
  begin
    hasVs := true;
    // Capture the preselected altitude once near enough for a smooth level-off.
    var toGo := alt - s.alt;
    if altCap or ((vs <> 0) and (toGo * MathSign(vs) < Max(Abs(vs) * 8, 30))) then
    begin
      altCap := true;
      var lim := Max(Abs(vs), 1);
      vsWant := clamp(toGo * 0.12, -lim, lim);
    end else vsWant := vs;
  end else if vert = VERT_GS then
  begin
    hasVs := true;
    var g: Variant := JNull;
    if Truthy(nav) then g := nav.reading.gs;
    if not IsNullish(g) then
    begin
      var nominal := s.gs * Tan(GS_DEG * D2R);
      vsWant := clamp(-nominal + JNum(g) * 2.5, -2 * nominal - 1, 0.5);
    end else vsWant := 0;
  end;
  if (vert = VERT_VS) and altCap and (Abs(alt - s.alt) < 15) then
  begin
    vert := VERT_ALT;
    _altHold := alt;
    altCap := false;
  end;
  // High-speed protection: past 95 % of the never-exceed speed it climbs,
  // as fast as it is over, to trade the speed for height.
  var vMax := JNum(p.spec.vne) * 0.95;
  fast := s.ias > vMax;
  if hasVs and fast then vsWant := Max(vsWant, Min((s.ias - vMax) * 0.4, 15));
  var pitchWant: Float;
  if not hasVs then pitchWant := _pitchHold
  else
  begin
    var vAir := Max(s.tas, 15);
    // The angle of attack that this needs is learned slowly.
    _iAoa := clamp(_iAoa + ((vsWant - s.vs) / vAir) * 0.3 * dt, -0.25, 0.3);
    pitchWant := clamp(ArcTan(vsWant / vAir) + _iAoa + ((vsWant - s.vs) / vAir) * 0.5, -15 * D2R, 18 * D2R);
  end;
  // Low-speed protection: near the stall it gives up the vertical speed and lowers the nose instead.
  var aMax := p.stallAlpha - 4 * D2R;
  slow := p.alpha > aMax;
  if slow then
  begin
    pitchWant := Min(pitchWant, s.pitch - (p.alpha - aMax) * 2);
    // (and keeps its learned angle of attack from winding up)
    _iAoa := Min(_iAoa, s.pitch - ArcTan(s.vs / Max(s.tas, 15)));
  end;
  var e := pitchWant - s.pitch;
  _iPitch := clamp(_iPitch + ((e * 1.5) / q) * dt, -0.6, 0.6);
  // (A banked aircraft needs more pull for the same pitch.)
  var turn := (1 / Max(Cos(s.bank), 0.5) - 1) * 0.6;
  var pitch := clamp((e * 4 - s.pitchRate * 1.5) / q + _iPitch + turn, -1, 1);

  // ---- autothrottle
  var throttleSet: Variant := JNull;
  if at then
  begin
    var err := spd - s.ias;
    _iThr := clamp(_iThr + err * 0.02 * dt, 0, 1);
    throttleSet := clamp(_iThr + err * 0.06, 0, 1);
  end;
  result := NewObj;
  result.pitch := clamp(pitch + pilot[0], -1, 1);
  result.roll := clamp(roll + pilot[1], -1, 1);
  result.throttleSet := throttleSet;
end;

function ftS(m: Float): String;
begin
  result := Fixed(m * FT, 0);
end;

function hdgS(h: Float): String;
begin
  result := 'HDG ' + PadStart(JStr(FMod(MathRound(RemEuclid(h, 360)), 360)), 3, '0');
end;

function TAutopilot.annunciation: array of TStrArray;
begin
  var onL: TStrArray := []; var armed: TStrArray := [];
  if lat = LAT_ROLL then onL.Add('ROL')
  else if lat = LAT_HDG then onL.Add(hdgS(hdg))
  else if navCap then
  begin
    if lat = LAT_NAV then onL.Add('NAV') else onL.Add('LOC');
  end else onL.Add(hdgS(hdg));
  if ((lat = LAT_NAV) or (lat = LAT_APR)) and not navCap then
  begin
    if lat = LAT_NAV then armed.Add('NAV') else armed.Add('LOC');
  end;
  if vert = VERT_PITCH then onL.Add('PIT')
  else if vert = VERT_ALT then onL.Add('ALT ' + ftS(_altHold))
  else if (vert = VERT_VS) and altCap then onL.Add('ALT* ' + ftS(alt))
  else if vert = VERT_VS then
  begin
    var v := MathRound(vs * FPM);
    var sg := '';
    if v >= 0 then sg := '+';
    onL.Add('VS ' + sg + JStr(v));
  end else onL.Add('GS');
  if (lat = LAT_APR) and not gsCap then armed.Add('GS');
  if (vert = VERT_VS) and not altCap then armed.Add('ALT ' + ftS(alt));
  if at then onL.Add('SPD ' + Fixed(spd * KT, 0));
  if slow then onL.Add('MIN SPD');
  if fast then onL.Add('MAX SPD');
  result := [onL, armed];
end;

function TAutopilot.drive(dt: Float; plane: TPlane; c: TControls; nav: Variant; now: Float = 0): Variant;
begin
  if (not on) or (dt <= 0) then exit(JNull);
  var r := step(apState(plane), plane, nav, [c.pitch, c.roll], dt);
  if Truthy(r.off) then
  begin
    disconnect(JStr(r.off), now);
    exit(r.off);
  end;
  c.pitch := JNum(r.pitch);
  c.roll := JNum(r.roll);
  if not IsNullish(r.throttleSet) then
  begin
    // The throttle keys take the power back from the autothrottle.
    if c.throttle <> 0 then at := false
    else c.throttleSet := r.throttleSet;
  end;
  result := JNull;
end;

procedure TAutopilot.disconnect(why: String = 'pilot'; now: Float = 0);
begin
  disengage;
  offAt := now;
  offWhy := why;
end;

function TAutopilot.toggle(plane: TPlane; now: Float = 0): String;
begin
  if on then
  begin
    disconnect(Off.Pilot, now);
    exit(JStr(AP_TEXT.off));
  end;
  if plane.onGround then exit(JStr(AP_TEXT.onlyInFlight));
  var s := apState(plane);
  if alt = 0 then sync(s);
  if lat = LAT_ROLL then
  begin
    setLat(LAT_HDG, s);
    hdg := MathRound(s.hdg);
  end;
  if vert = VERT_PITCH then setVert(VERT_ALT, s);
  engage(s);
  result := JStr(AP_TEXT.on);
end;

function TAutopilot.pressLat(m: String; plane: TPlane; navTuned: Boolean; now: Float = 0): Variant;
begin
  var s := apState(plane);
  if on and (lat = m) and (m <> LAT_HDG) then m := LAT_HDG;
  if (not on) and (alt = 0) then sync(s);
  var msg: Variant := JNull;
  // NAV and APR stay armed, flying the heading bug, until NAV 1 has the course.
  if ((m = LAT_NAV) or (m = LAT_APR)) and not navTuned then msg := AP_TEXT.tuneNav;
  setLat(m, s);
  if not on then
  begin
    var t := toggle(plane, now);
    if not Truthy(msg) then msg := t;
  end;
  result := msg;
end;

function TAutopilot.pressVert(m: String; plane: TPlane; now: Float = 0): Variant;
begin
  var s := apState(plane);
  if (not on) and (alt = 0) then sync(s);
  if (m = VERT_VS) and (vert = VERT_VS) then setVert(VERT_ALT, s)
  else setVert(m, s);
  if on then result := JNull else result := toggle(plane, now);
end;

procedure TAutopilot.toggleAt(plane: TPlane);
begin
  at := not at;
  if at and (spd <= 0) then spd := plane.ias;
end;

procedure TAutopilot.stepHdg(deg: Float);
begin
  hdg := RemEuclid(hdg + deg, 360);
end;

procedure TAutopilot.stepAlt(up: Boolean);
begin
  var d: Float := -100;
  if up then d := 100;
  alt := Max(MathRound((alt * FT) / 100) * 100 + d, 0) / FT;
end;

procedure TAutopilot.stepVs(up: Boolean);
begin
  var d: Float := -100;
  if up then d := 100;
  vs := clamp(MathRound((vs * FPM) / 100) * 100 + d, -4000, 4000) / FPM;
end;

procedure TAutopilot.stepSpd(up: Boolean);
begin
  var d: Float := -5;
  if up then d := 5;
  spd := Max(MathRound(spd * KT) + d, 40) / KT;
end;

function onOffS(b: Boolean): String;
begin
  if b then result := 'ON' else result := 'OFF';
end;

function TAutopilot.hotState(const id: String): Variant;
begin
  if id = 'ap' then exit(onOffS(on));
  if (id = 'ap_hdg') or (id = 'ap_hdg_right') or (id = 'ap_hdg_left') then exit(hdgS(hdg) + '°');
  if (id = 'ap_alt') or (id = 'ap_alt_up') or (id = 'ap_alt_down') then exit('ALT ' + Fixed(alt * FT, 0) + ' ft');
  if (id = 'ap_nav') or (id = 'ap_apr') then
  begin
    var m := LAT_APR;
    if id = 'ap_nav' then m := LAT_NAV;
    if (not on) or (lat <> m) then exit('OFF');
    if navCap then exit('ON') else exit('ARMED');
  end;
  if (id = 'ap_vs') or (id = 'ap_vs_up') or (id = 'ap_vs_down') then
  begin
    var v := MathRound(vs * FPM);
    var sg := '';
    if v >= 0 then sg := '+';
    var tail := ' (off)';
    if on and (vert = VERT_VS) then tail := '';
    exit('VS ' + sg + JStr(v) + ' ft/min' + tail);
  end;
  if (id = 'ap_at') or (id = 'ap_spd_up') or (id = 'ap_spd_down') then exit('A/T ' + onOffS(at) + ' · ' + Fixed(spd * KT, 0) + ' kt');
  result := JNull;
end;

end.
