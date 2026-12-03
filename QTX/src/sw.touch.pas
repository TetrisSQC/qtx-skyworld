unit sw.touch;

// 1:1 port of NativeJS/src/touch.js
// Touch controls for phones and tablets: shown in flight once the screen has
// been touched (or the device has no finer pointer than a finger).
//
// Left: the stick (drag: up nose down, down nose up, sideways roll; it
// springs back to the middle when let go), the rudder buttons beneath it.
// Right: the throttle lever (drag; it stays where it was left, and follows
// the keys and the autopilot while it is not touched). Between them the
// buttons: engine, flaps, gear, brakes (held), camera, and the pause menu.
//
// Tilt ("Neigen"): the device's attitude flies the stick instead, measured
// from how it was held when tilt was switched on (tilt the top towards you:
// nose up; tilt it sideways: roll). A finger on the stick takes over while
// it is there. iOS asks the player's permission once (and only over https).
//
// What they do goes through the input: the stick, rudder, lever and brakes as
// `input.touch` (a JS object), the presses as the actions the keys stand for.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.input;

type
  TTouchControls = class
  public
    input: TUserInput;
    // {pitch, roll, yaw, throttle (null: untouched), brake}
    state: Variant;
    seen, visible, flying, leverHeld, stickHeld: Boolean;
    lever: Float;
    // {on, zero, raw, val: [p, r], t}
    tilt: Variant;
    onOrient: Variant;
    noteT: Variant;
    el, stickEl, knob, thr, leverBar, leverKnob: Variant;
    // input: the input whose `touch` and `pressed` these fill
    constructor Create(ainput: TUserInput);
    // Tilt on or off (asked: from a tap, where iOS may ask the player's permission); a promise
    function setTilt(&on: Boolean; asked: Boolean = true): Variant;
    procedure tiltNote(const text: String);
    // the tilt's stick, smoothed: [pitch, roll] -1..1
    function tiltStick: TFloatArray;
    procedure build;
    // the lever drawn at v (0..1)
    procedure show(v: Float);
    // Each frame: flying (and not paused) or not, and the aircraft's throttle
    // (the lever follows it while no finger is on it).
    procedure frame(aflying: Boolean; throttle: Float = 0);
    procedure update;
  end;

implementation

function TILT_FULL: Float; begin result := 25; end;
function TILT_DEAD: Float; begin result := 1.5; end;
function TILT_TAU: Float; begin result := 0.08; end;

function coarse: Boolean;
begin
  asm @result = typeof matchMedia === 'function' && matchMedia('(pointer: coarse)').matches; end;
end;

function wrap180(a: Float): Float;
begin
  result := FMod(FMod(a + 180, 360) + 360, 360) - 180;
end;

// the device's tilt as the screen shows it: [sideways, towards the player] in degrees
function screenTilt(beta, gamma: Float): Variant;
begin
  var ang: Float;
  asm @ang = (((typeof screen !== 'undefined' && screen.orientation ? screen.orientation.angle : undefined) ?? window.orientation ?? 0) + 360) % 360; end;
  if ang = 90 then exit(Arr([beta, -gamma]));
  if ang = 270 then exit(Arr([-beta, gamma]));
  if ang = 180 then exit(Arr([-gamma, -beta]));
  result := Arr([gamma, beta]);
end;

function boxProc(p: procedure (e: Variant)): Variant;
begin
  asm @result = @p; end;
end;

function storeGet(const k: String): Variant;
begin
  asm try { @result = localStorage.getItem(@k); } catch (e) { @result = null; } end;
end;

procedure storeSet(const k, v: String);
begin
  asm try { localStorage.setItem(@k, @v); } catch (e) {} end;
end;

constructor TTouchControls.Create(ainput: TUserInput);
begin
  input := ainput;
  state := O(['pitch', 0, 'roll', 0, 'yaw', 0, 'throttle', JNull, 'brake', false]);
  input.touch := state;
  seen := coarse;
  visible := false;
  flying := false;
  lever := 0;
  leverHeld := false;
  stickHeld := false;
  // tilt: on, its neutral attitude, the raw and smoothed readings
  tilt := O(['on', false, 'zero', JNull, 'raw', JNull, 'val', Arr([0, 0]), 't', 0]);
  var me := Self;
  onOrient := boxProc(procedure (e: Variant)
    begin
      if IsNullish(e.beta) or IsNullish(e.gamma) then
      begin
        // (JS tests === null only)
        if SameValue(e.beta, JNull) or SameValue(e.gamma, JNull) then exit;
      end;
      me.tilt.raw := screenTilt(JNum(e.beta), JNum(e.gamma));
      if not Truthy(me.tilt.zero) then me.tilt.zero := me.tilt.raw;
    end);
  JWin.addEventListener('pointerdown', procedure (e: Variant)
    begin
      if (JStr(e.pointerType) = 'touch') and not me.seen then
      begin
        me.seen := true;
        me.update;
      end;
    end, true);
  build;
  if JStr(storeGet('sw-tilt')) = '1' then setTilt(true, false);
end;

function TTouchControls.setTilt(&on: Boolean; asked: Boolean = true): Variant;
var
  me: TTouchControls;
  btn: Variant;
  finish: procedure;
begin
  me := Self;
  btn := el.querySelector('[data-tilt]');
  finish := procedure
    begin
      if &on then
      begin
        JWin.addEventListener('deviceorientation', me.onOrient);
        me.tilt.zero := JNull;
        me.tilt.raw := JNull;
      end
      else
      begin
        JWin.removeEventListener('deviceorientation', me.onOrient);
        if not me.stickHeld then
        begin
          me.state.roll := 0;
          me.state.pitch := 0;
          if Truthy(me.knob) then me.knob.style.transform := '';
        end;
      end;
      me.tilt.on := &on;
      me.tilt.val := Arr([0, 0]);
      if Truthy(btn) then
      begin
        btn.classList.toggle('on', &on);
        if &on then btn.textContent := 'Neigen an' else btn.textContent := 'Neigen';
      end;
      if &on then storeSet('sw-tilt', '1') else storeSet('sw-tilt', '0');
    end;
  result := JPromiseCtor.resolve();
  if &on then
  begin
    var D := JWin.DeviceOrientationEvent;
    if not Truthy(D) then
    begin
      tiltNote('Dieses Gerät meldet keine Lage.');
      exit;
    end;
    if JTypeOf(D.requestPermission) = 'function' then
    begin
      if not asked then exit; // (iOS: only from a tap)
      var ok := procedure (r: Variant)
        begin
          if JStr(r) <> 'granted' then
          begin
            me.tiltNote('Ohne Erlaubnis für Bewegung und Ausrichtung geht Neigen nicht.');
            exit;
          end;
          finish();
        end;
      var fail := procedure (e: Variant)
        begin
          if Truthy(JWin.isSecureContext) then
          begin
            var nm: String;
            asm @nm = String((@e) && (@e).name || (@e)); end;
            me.tiltNote('Bewegung und Ausrichtung nicht freigegeben (' + nm + ').');
          end
          else me.tiltNote('Neigen braucht eine sichere Verbindung (https).');
        end;
      var okv, failv: Variant;
      asm @okv = @ok; @failv = @fail; end;
      result := D.requestPermission().then(okv, failv);
      exit;
    end;
  end;
  finish();
end;

procedure TTouchControls.tiltNote(const text: String);
begin
  var n := el.querySelector('.tc-note');
  n.textContent := text;
  n.hidden := false;
  JWin.clearTimeout(noteT);
  noteT := JWin.setTimeout(procedure begin n.hidden := true; end, 3500);
end;

function TTouchControls.tiltStick: TFloatArray;
begin
  var t := tilt;
  if (not Truthy(t.on)) or (not Truthy(t.raw)) or (not Truthy(t.zero)) then
  begin
    result := [0.0, 0.0];
    exit;
  end;
  var now := PerfNow / 1000;
  var t0 := JNum(t.t);
  if t0 = 0 then t0 := now;
  var dt := Min(Max(now - t0, 0), 0.1);
  t.t := now;
  var ax := function (i: Integer): Float
    begin
      var d := wrap180(JNum(t.raw[i]) - JNum(t.zero[i]));
      var m := Max(Abs(d) - TILT_DEAD, 0) * MathSign(d);
      result := Min(Max(m / (TILT_FULL - TILT_DEAD), -1), 1);
    end;
  var k: Float := 1;
  if dt > 0 then k := 1 - Exp(-dt / TILT_TAU);
  var v0 := JNum(t.val[0]); var v1 := JNum(t.val[1]);
  result := [v0 + (ax(1) - v0) * k, v1 + (ax(0) - v1) * k];
  t.val := Arr([result[0], result[1]]);
end;

// (a little dead zone in the middle, then the whole travel)
function deadZone(v: Float): Float;
begin
  if Abs(v) < 0.06 then result := 0 else result := (v - MathSign(v) * 0.06) / 0.94;
end;

// a pressed-once button: pushes its action
procedure actButton(me: TTouchControls; b: Variant);
begin
  b.addEventListener('pointerdown', procedure (e: Variant)
    begin
      e.preventDefault();
      me.input.pressed.push(b.dataset.act);
      b.classList.add('on');
      JWin.setTimeout(procedure begin b.classList.remove('on'); end, 160);
    end);
end;

// a held button: brake, rudder left / right
procedure holdButton(me: TTouchControls; b: Variant);
begin
  var setv := procedure (v: Boolean)
    begin
      var h := JStr(b.dataset.hold);
      var st := me.state;
      if h = 'brake' then st.brake := v
      else if h = 'yawL' then
      begin
        if v then st.yaw := -1 else if JNum(st.yaw) = -1 then st.yaw := 0;
      end
      else if h = 'yawR' then
      begin
        if v then st.yaw := 1 else if JNum(st.yaw) = 1 then st.yaw := 0;
      end;
      b.classList.toggle('on', v);
    end;
  b.addEventListener('pointerdown', procedure (e: Variant)
    begin
      e.preventDefault();
      b.setPointerCapture(e.pointerId);
      setv(true);
    end);
  for var t in ['pointerup', 'pointercancel', 'lostpointercapture'] do b.addEventListener(t, procedure begin setv(false); end);
end;

procedure TTouchControls.build;
var
  me: TTouchControls;
  stick, kn, lev: Variant;
  sid, lid: Variant;
begin
  me := Self;
  var e := JDoc.createElement('div');
  e.id := 'touch';
  e.hidden := true;
  // [label, action pressed once | '', held: 'brake' | 'yawL' | 'yawR' | '', class]
  var buttons: TStrArray := [
    'Motor', 'engines', '', 'eng',
    'Klappen ▼', 'flaps_down', '', '',
    'Klappen ▲', 'flaps_up', '', '',
    'Fahrwerk', 'gear', '', '',
    'Bremse', '', 'brake', '',
    'Kamera', 'camera', '', ''];
  var bh := '';
  for var bi := 0 to 5 do
  begin
    var lb := buttons[4 * bi]; var ac := buttons[4 * bi + 1]; var hd := buttons[4 * bi + 2]; var cl := buttons[4 * bi + 3];
    var att1 := ''; var att2 := '';
    if ac <> '' then att1 := 'data-act="' + ac + '"';
    if hd <> '' then att2 := 'data-hold="' + hd + '"';
    bh := bh + '<button type="button" class="' + cl + '" ' + att1 + ' ' + att2 + '>' + lb + '</button>';
  end;
  e.innerHTML := #10
    + '      <button type="button" class="tc-pause" aria-label="Pause und Menü"><svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><rect x="6" y="5" width="4" height="14" rx="1"/><rect x="14" y="5" width="4" height="14" rx="1"/></svg></button>'#10
    + '      <div class="tc-left">'#10
    + '        <div class="tc-stick" aria-label="Steuerknüppel"><i></i></div>'#10
    + '        <div class="tc-rudder"><button type="button" data-hold="yawL" aria-label="Seitenruder links">◀</button><span>Ruder</span><button type="button" data-hold="yawR" aria-label="Seitenruder rechts">▶</button></div>'#10
    + '      </div>'#10
    + '      <p class="tc-note" hidden></p>'#10
    + '      <div class="tc-btns"><button type="button" data-tilt class="tilt" title="Mit dem Gerät steuern; die Haltung beim Einschalten ist die Mitte">Neigen</button>' + bh + '</div>'#10
    + '      <div class="tc-right">'#10
    + '        <div class="tc-lever" aria-label="Gashebel"><b></b><i></i></div>'#10
    + '        <small>Gas <span id="tc-thr">0 %</span></small>'#10
    + '      </div>';
  JDoc.body.append(e);
  el := e;
  // (nothing here reaches the canvas: no looking round, no cockpit clicks)
  for var t in ['pointerdown', 'pointermove', 'pointerup', 'wheel', 'contextmenu', 'dblclick'] do e.addEventListener(t, procedure (x: Variant) begin x.stopPropagation(); end);
  e.addEventListener('contextmenu', procedure (x: Variant) begin x.preventDefault(); end);

  e.querySelector('.tc-pause').addEventListener('pointerdown', procedure (x: Variant)
    begin
      x.preventDefault();
      me.input.pressed.push('pause');
    end);
  var acts := e.querySelectorAll('[data-act]');
  for var i := 0 to ArrLen(acts) - 1 do actButton(me, acts[i]);
  // (a click, not pointerdown: WebKit only lets a click or touchend ask for the motion sensors)
  e.querySelector('[data-tilt]').addEventListener('click', procedure (x: Variant)
    begin
      x.preventDefault();
      me.setTilt(not Truthy(me.tilt.on));
    end);
  var holds := e.querySelectorAll('[data-hold]');
  for var i := 0 to ArrLen(holds) - 1 do holdButton(me, holds[i]);

  // the stick: its knob follows the finger inside the ring, back to the middle when let go
  stick := e.querySelector('.tc-stick');
  kn := stick.querySelector('i');
  stickEl := stick;
  knob := kn;
  sid := JNull;
  var move := procedure (x: Variant)
    begin
      var r := stick.getBoundingClientRect();
      var RR := JNum(r.width) / 2;
      var px := (JNum(x.clientX) - JNum(r.left) - RR) / RR; var py := (JNum(x.clientY) - JNum(r.top) - RR) / RR;
      var l := Hypot2(px, py);
      if l > 1 then
      begin
        px := px / l;
        py := py / l;
      end;
      // (a little dead zone in the middle, then the whole travel)
      me.state.roll := deadZone(px);
      me.state.pitch := deadZone(py);
      kn.style.transform := 'translate(' + JStr(px * RR * 0.62) + 'px, ' + JStr(py * RR * 0.62) + 'px)';
    end;
  stick.addEventListener('pointerdown', procedure (x: Variant)
    begin
      x.preventDefault();
      sid := x.pointerId;
      stick.setPointerCapture(sid);
      me.stickHeld := true;
      stick.classList.add('on');
      move(x);
    end);
  stick.addEventListener('pointermove', procedure (x: Variant) begin if SameValue(x.pointerId, sid) then move(x); end);
  var letGo := boxProc(procedure (x: Variant)
    begin
      if not SameValue(x.pointerId, sid) then exit;
      sid := JNull;
      me.stickHeld := false;
      me.state.roll := 0;
      me.state.pitch := 0;
      kn.style.transform := '';
      stick.classList.remove('on');
    end);
  stick.addEventListener('pointerup', letGo);
  stick.addEventListener('pointercancel', letGo);

  // the lever: 0 at the bottom, full at the top; where the finger is, outright
  lev := e.querySelector('.tc-lever');
  lid := JNull;
  var setLever := procedure (x: Variant)
    begin
      var r := lev.getBoundingClientRect();
      var v := Min(Max(1 - (JNum(x.clientY) - JNum(r.top) - 14) / Max(JNum(r.height) - 28, 1), 0), 1);
      me.state.throttle := v;
      me.show(v);
    end;
  lev.addEventListener('pointerdown', procedure (x: Variant)
    begin
      x.preventDefault();
      lid := x.pointerId;
      lev.setPointerCapture(lid);
      me.leverHeld := true;
      setLever(x);
    end);
  lev.addEventListener('pointermove', procedure (x: Variant) begin if SameValue(x.pointerId, lid) then setLever(x); end);
  var leverUp := boxProc(procedure (x: Variant)
    begin
      if not SameValue(x.pointerId, lid) then exit;
      lid := JNull;
      me.leverHeld := false;
      // (left where it is: the plane's own lever keeps the setting)
      me.state.throttle := JNull;
    end);
  lev.addEventListener('pointerup', leverUp);
  lev.addEventListener('pointercancel', leverUp);
  thr := e.querySelector('#tc-thr');
  leverBar := lev.querySelector('b');
  leverKnob := lev.querySelector('i');
end;

procedure TTouchControls.show(v: Float);
begin
  lever := v;
  var pct := MathRound(v * 100);
  thr.textContent := JStr(pct) + ' %';
  leverBar.style.height := JStr(pct) + '%';
  leverKnob.style.bottom := 'calc(' + JStr(pct) + '% - ' + JStr(pct * 0.28) + 'px)';
end;

procedure TTouchControls.frame(aflying: Boolean; throttle: Float = 0);
begin
  flying := aflying;
  update;
  // tilt flies the stick while no finger is on it (the knob shows where)
  if visible and Truthy(tilt.on) and not stickHeld then
  begin
    var pr := tiltStick;
    state.pitch := pr[0];
    state.roll := pr[1];
    var RR := JNum(stickEl.getBoundingClientRect().width) / 2;
    knob.style.transform := 'translate(' + JStr(pr[1] * RR * 0.62) + 'px, ' + JStr(pr[0] * RR * 0.62) + 'px)';
  end;
  if visible and (not leverHeld) and (Abs(throttle - lever) > 0.004) then show(throttle);
end;

procedure TTouchControls.update;
begin
  var v := flying and seen;
  if v = visible then exit;
  visible := v;
  el.hidden := not v;
  JDoc.body.classList.toggle('touch-fly', v);
  if not v then ObjAssign(state, O(['pitch', 0, 'roll', 0, 'yaw', 0, 'throttle', JNull, 'brake', false]));
end;

end.
