unit sw.input;

// 1:1 port of NativeJS/src/input.js
// Keyboard, mouse and gamepad, with the Rust version's default bindings
// (bind.rs ACTIONS, main.rs Game::controls / gamepad).
//
// Held axes: W/S or arrows pitch, A/D or arrows roll, Q/E rudder,
// Shift/Ctrl throttle up/down, B brakes, O starter, Z reversers (jets),
// Space afterburners (fighters).
// Presses: F/V flaps down/up, L gear, . parking brake, I ignition,
// Numpad7/1 (or Home/End) trim, PageUp/Down mixture, C camera, H HUD,
// R respawn, P pause, 1 engine auto-start, Insert battery master, 6 canopy,
// / speedbrake (airliners),
// K heading indicator to the compass, X altimeter to the QNH, [ ] OBS (held).
// Web-only (in Rust these are mouse-only): J / U NAV 1 next / previous
// station (J next, U previous), Comma / M the ADF's.
//
// The mouse (main.rs window events): in the cockpit, the left button on a
// control works it (`hooks.down`/`up`, see cockpit) and the wheel over one
// turns it (`hooks.wheel`); anywhere else the left (or right) button drags to
// look round and the wheel zooms. The middle button drags to lean (a click
// sits back up). A control works through the key its action stands for:
// `key()` presses it once, `hotKeys` holds it (as Rust's `hot_keys`).
//
// Keys can be moved and joysticks, pedals and throttles bound (bindings): a
// moved key is translated back to the default key it stands for as it comes
// in, so everything below (and the cockpit's hotspots, which press
// ACTION_KEYS) still speaks in the default keys. A device button does what
// its action's key does; a device axis drives the stick, rudder, throttle,
// toe brakes or trim wheel.
//
// JS `Input` is TUserInput (sw.airframe has an `Input`). keys, hotKeys and
// devKeys are JS Sets, mouse and the extra inputs JS objects.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.bindings, sw.plane;

type
  // the cockpit's say over the mouse: { down() -> bool, up(), wheel(d) -> bool, moved() }
  TInputHooks = class
  public
    down: function: Boolean;
    up: procedure;
    wheel: function(d: Float): Boolean;
    moved: procedure;
  end;

  TUserInput = class
  public
    // the moved keys and the bound devices (bindings)
    bindings: TBindings;
    // default keys held by a device button bound to their action
    devKeys: Variant;
    keys: Variant;
    // keys the mouse holds down over a cockpit control (Rust `hot_keys`)
    hotKeys: Variant;
    pressed: Variant;
    mouse: Variant;
    // where the pointer is over the canvas (CSS px), whatever it is doing; null: off it
    cursor: Variant;
    hooks: TInputHooks;
    hotDown: Boolean;
    lastDownHot: Boolean;
    leanDrag: Variant;
    target: Variant;
    pad: Variant;
    padPrev: Variant;
    // the pad, not the mouse, points at the cockpit's controls (the aim dot)
    padAim: Boolean;
    // the touch controls' stick, rudder, lever and brakes (touch), or null
    touch: Variant;
    // fingers (and the mouse) down on the canvas: id -> last position
    ptrs: Variant;
    pinch: Float;
    constructor Create(atarget: Variant); overload;
    constructor Create(atarget: Variant; abindings: TBindings); overload;
    function k(const codes: array of String): Boolean;
    // What pressing a key once does (Rust `Game::key`): its press action, if any.
    procedure key(code: Variant);
    function ax(pos, neg: Boolean): Float;
    // actions pressed since the last call
    function takePressed: Variant;
    function takeMouse: Variant;
    // Fill a physics Controls object from the keys and a gamepad.
    // Returns extra continuous inputs: {trim, mixture, obs, look, trimSet}.
    function apply(c: TControls): Variant;
    // Joysticks, pedals, throttles (bindings): their buttons as their
    // actions' keys, their axes onto the controls where the keys leave them.
    procedure devices(c: TControls; extra: Variant);
    // standard-mapping gamepad, the Rust defaults (MSFS layout)
    procedure gamepad(c: TControls; extra: Variant);
  end;

// What pressing a (default) key once does.
function PRESS_ACTIONS: Variant;
// The key each action stands for: what a cockpit control presses or holds.
function ACTION_KEYS: Variant;
// The pad buttons that do each action, for the aim dot's label.
function PAD_SPEC: Variant;

implementation

var
  gShift, gPress, gActionKeys, gPadSpec: Variant;

// presses that change with Shift held: [plain, shifted]
function SHIFT_ACTIONS: Variant;
begin
  if not Truthy(gShift) then
    asm @gShift = { KeyJ: ['nav_next'], KeyU: ['nav_prev'], Comma: ['adf_next'], KeyM: ['adf_prev', 'mute'] }; end;
  result := gShift;
end;

function hasKey(o: Variant; k: Variant): Boolean;
begin
  asm @result = (@k in @o); end;
end;

function PRESS_ACTIONS: Variant;
begin
  if not Truthy(gPress) then
  begin
    var o := NewObj;
    var a := ACTIONS;
    var sh := SHIFT_ACTIONS;
    for var i := 0 to ArrLen(a) - 1 do
    begin
      var x := a[i];
      if (not Truthy(x.hold)) and (not hasKey(sh, x.key)) and (JStr(x.id) <> 'engine_auto') and (JStr(x.id) <> 'pause_menu') then o[JStr(x.key)] := x.id;
    end;
    o.Escape := 'pause';
    o.F4 := 'engines';
    gPress := Frozen(o);
  end;
  result := gPress;
end;

function ACTION_KEYS: Variant;
begin
  if not Truthy(gActionKeys) then
  begin
    var o := NewObj;
    var dk := DEFAULT_KEYS;
    for var id in ObjKeys(dk) do if (id <> 'pause_menu') and (id <> 'engine_auto') then o[id] := dk[id];
    gActionKeys := Frozen(o);
  end;
  result := gActionKeys;
end;

function PAD_SPEC: Variant;
begin
  if not Truthy(gPadSpec) then
    asm
      @gPadSpec = Object.freeze({
        throttle_up: 'A', throttle_down: 'B', brakes: 'X', flaps_up: 'LB', flaps_down: 'RB', gear: 'L3',
        camera: 'View', pause: 'Menu', parking_brake: 'Y+B', trim_down: 'Y+↑', trim_up: 'Y+↓', engines: 'Y+L3',
      });
    end;
  result := gPadSpec;
end;

type
  TEvProc = procedure(e: Variant);

procedure listen(t: Variant; const typ: String; fn: TEvProc; opts: Variant);
begin
  var f: Variant;
  asm @f = @fn; end;
  t.addEventListener(typ, f, opts);
end;

function isFormField(t: Variant): Boolean;
begin
  asm
    @result = (typeof HTMLInputElement !== 'undefined' && @t instanceof HTMLInputElement)
      || (typeof HTMLSelectElement !== 'undefined' && @t instanceof HTMLSelectElement);
  end;
end;

function getPads: Variant;
begin
  asm @result = (typeof navigator !== 'undefined' && navigator.getGamepads) ? navigator.getGamepads() : []; end;
end;

function startsWith(s: Variant; const p: String): Boolean;
begin
  result := Truthy(s.startsWith(p));
end;

{ TUserInput }

constructor TUserInput.Create(atarget: Variant);
begin
  Create(atarget, TBindings.load);
end;

constructor TUserInput.Create(atarget: Variant; abindings: TBindings);
begin
  bindings := abindings;
  devKeys := NewSet;
  keys := NewSet;
  hotKeys := NewSet;
  pressed := NewArr;
  mouse := NewObj;
  mouse.dx := 0; mouse.dy := 0; mouse.down := false; mouse.wheel := 0; mouse.lean := Arr([0, 0]); mouse.centre := false;
  cursor := JNull;
  hooks := TInputHooks.Create;
  hotDown := false;
  lastDownHot := false;
  leanDrag := JNull;
  target := atarget;
  pad := JNull;
  padPrev := NewArr;
  padAim := false;
  touch := JNull;
  ptrs := NewMap;
  pinch := 0;
  var win := JWin;
  var tg := atarget;
  var me := Self;
  var at := function (e: Variant): Variant
    begin
      var r := tg.getBoundingClientRect();
      result := Arr([JNum(e.clientX) - JNum(r.left), JNum(e.clientY) - JNum(r.top)]);
    end;
  var release := procedure (e: Variant)
    begin
      if Truthy(e) then me.ptrs.delete(e.pointerId) else me.ptrs.clear();
      if me.hotDown and ((not Truthy(e)) or (JNum(e.button) = 0)) then
      begin
        me.hotDown := false;
        if Assigned(me.hooks.up) then me.hooks.up;
      end;
      if Truthy(me.leanDrag) and ((not Truthy(e)) or (JNum(e.button) = 1)) then
      begin
        var st := me.leanDrag.start; var la := me.leanDrag.last;
        if Hypot2(JNum(st[0]) - JNum(la[0]), JNum(st[1]) - JNum(la[1])) < 3 then me.mouse.centre := true;
        me.leanDrag := JNull;
      end;
      if (not Truthy(e)) or (JNum(e.button) = 0) or (JNum(e.button) = 2) then me.mouse.down := false;
    end;
  listen(win, 'keydown', procedure (e: Variant)
    begin
      // a key being bound on the settings page: it goes there, nowhere else
      var cap := me.bindings.capture;
      if (not IsNullish(cap)) and SameValue(cap.kind, 'key') then
      begin
        if not Truthy(e.&repeat) then me.bindings.captureKey(e.code);
        e.preventDefault();
        e.stopImmediatePropagation();
        exit;
      end;
      if isFormField(e.target) then exit;
      var code := me.bindings.mapKey(e.code);
      if startsWith(e.code, 'Arrow') or SameValue(e.code, 'Space') or startsWith(e.code, 'Page') then e.preventDefault();
      if not Truthy(code) then exit;
      if not Truthy(e.&repeat) then me.key(code);
      me.keys.add(code);
    end, true);
  listen(win, 'keyup', procedure (e: Variant)
    begin
      var code := me.bindings.mapKey(e.code);
      if Truthy(code) then me.keys.delete(code);
    end, Undefined);
  listen(win, 'blur', procedure (e: Variant)
    begin
      me.keys.clear();
      release(JNull);
    end, Undefined);
  listen(tg, 'contextmenu', procedure (e: Variant) begin e.preventDefault(); end, Undefined);
  listen(tg, 'pointerdown', procedure (e: Variant)
    begin
      me.cursor := at(e);
      tg.setPointerCapture(e.pointerId);
      me.ptrs.set(e.pointerId, me.cursor);
      // two fingers: they pinch to zoom, neither looks round
      if JNum(me.ptrs.size) = 2 then
      begin
        var vs: Variant;
        var pm := me.ptrs;
        asm @vs = [...(@pm).values()]; end;
        me.pinch := Hypot2(JNum(vs[0][0]) - JNum(vs[1][0]), JNum(vs[0][1]) - JNum(vs[1][1]));
        me.mouse.down := false;
        exit;
      end;
      var btn := JNum(e.button);
      if btn = 1 then
      begin
        // the middle button: lean (a click without moving sits back up)
        var ld := NewObj;
        ld.start := me.cursor; ld.last := me.cursor;
        me.leanDrag := ld;
        e.preventDefault();
        exit;
      end;
      // In the cockpit, a click on a control works it (main.rs `hot_click`).
      me.lastDownHot := false;
      if (btn = 0) and Assigned(me.hooks.down) and me.hooks.down() then
      begin
        me.hotDown := true;
        me.lastDownHot := true;
        exit;
      end;
      if (btn = 0) or (btn = 2) then me.mouse.down := true;
    end, Undefined);
  listen(tg, 'pointerup', release, Undefined);
  listen(tg, 'pointercancel', procedure (e: Variant) begin release(JNull); end, Undefined);
  listen(tg, 'pointermove', procedure (e: Variant)
    begin
      var p := at(e);
      // (how far this pointer moved: Safari gives touches no movementX)
      var last := me.ptrs.get(e.pointerId);
      if Truthy(last) then me.ptrs.set(e.pointerId, p);
      if JNum(me.ptrs.size) >= 2 then
      begin
        if not Truthy(last) then exit;
        var vs: Variant;
        var pm := me.ptrs;
        asm @vs = [...(@pm).values()]; end;
        var d := Hypot2(JNum(vs[0][0]) - JNum(vs[1][0]), JNum(vs[0][1]) - JNum(vs[1][1]));
        if me.pinch > 0 then me.mouse.wheel := JNum(me.mouse.wheel) + (d - me.pinch) / 40;
        me.pinch := d;
        exit;
      end;
      // The mouse moved (not just a twitch): it points at the controls again, not the pad.
      var cur := me.cursor;
      if (not Truthy(cur)) or (Abs(JNum(p[0]) - JNum(cur[0])) + Abs(JNum(p[1]) - JNum(cur[1])) > 3) then
        if Assigned(me.hooks.moved) then me.hooks.moved;
      me.cursor := p;
      if Truthy(me.leanDrag) then
      begin
        var sc := 0.85 / Max(JNum(tg.clientHeight), 1);
        var la := me.leanDrag.last;
        var lean := me.mouse.lean;
        lean[0] := JNum(lean[0]) + (JNum(p[0]) - JNum(la[0])) * sc;
        lean[1] := JNum(lean[1]) + (JNum(la[1]) - JNum(p[1])) * sc;
        me.leanDrag.last := p;
        exit;
      end;
      if not Truthy(me.mouse.down) then exit;
      if Truthy(last) then
      begin
        me.mouse.dx := JNum(me.mouse.dx) + (JNum(p[0]) - JNum(last[0]));
        me.mouse.dy := JNum(me.mouse.dy) + (JNum(p[1]) - JNum(last[1]));
      end else
      begin
        me.mouse.dx := JNum(me.mouse.dx) + JNum(e.movementX);
        me.mouse.dy := JNum(me.mouse.dy) + JNum(e.movementY);
      end;
    end, Undefined);
  listen(tg, 'pointerleave', procedure (e: Variant)
    begin
      if (not Truthy(me.mouse.down)) and not me.hotDown then me.cursor := JNull;
    end, Undefined);
  var wopts := NewObj;
  wopts.passive := false;
  listen(tg, 'wheel', procedure (e: Variant)
    begin
      e.preventDefault();
      // notches, up (away) positive (winit's LineDelta; pixels: about 100 a notch)
      var mode := JNum(e.deltaMode);
      var dy := JNum(e.deltaY);
      var d: Float;
      if mode = 1 then d := -dy / 3 else if mode = 2 then d := -dy else d := -dy / 100;
      if not Truthy(d) then exit;
      // A cockpit control under the mouse takes it (main.rs `hot_wheel`).
      if Assigned(me.hooks.wheel) and me.hooks.wheel(d) then exit;
      me.mouse.wheel := JNum(me.mouse.wheel) + d;
    end, wopts);
  // (a double click on a cockpit control is two clicks on it, not a view reset)
  listen(tg, 'dblclick', procedure (e: Variant)
    begin
      if not me.lastDownHot then me.pressed.push('view_reset');
    end, Undefined);
end;

function TUserInput.k(const codes: array of String): Boolean;
begin
  for var c in codes do
    if Truthy(keys.has(c)) or Truthy(hotKeys.has(c)) or Truthy(devKeys.has(c)) then exit(true);
  result := false;
end;

procedure TUserInput.key(code: Variant);
begin
  var pa := PRESS_ACTIONS[code];
  if Truthy(pa) then pressed.push(pa);
  var sa := SHIFT_ACTIONS[code];
  if Truthy(sa) then
  begin
    var shift := Truthy(keys.has('ShiftLeft')) or Truthy(keys.has('ShiftRight'));
    var a: Variant;
    if shift and Truthy(sa[1]) then a := sa[1] else a := sa[0];
    if Truthy(a) then pressed.push(a);
  end;
end;

function TUserInput.ax(pos, neg: Boolean): Float;
begin
  result := 0;
  if pos then result := result + 1;
  if neg then result := result - 1;
end;

function TUserInput.takePressed: Variant;
begin
  result := pressed;
  pressed := NewArr;
end;

function TUserInput.takeMouse: Variant;
begin
  var m := ObjAssign(NewObj, mouse);
  m.lean := mouse.lean.slice();
  mouse.dx := 0; mouse.dy := 0; mouse.wheel := 0;
  mouse.lean := Arr([0, 0]);
  mouse.centre := false;
  result := m;
end;

function TUserInput.apply(c: TControls): Variant;
begin
  c.pitch := ax(k(['KeyS', 'ArrowDown']), k(['KeyW', 'ArrowUp']));
  c.roll := ax(k(['KeyD', 'ArrowRight']), k(['KeyA', 'ArrowLeft']));
  c.yaw := ax(k(['KeyE']), k(['KeyQ']));
  c.throttle := ax(k(['ShiftLeft', 'ShiftRight']), k(['ControlLeft', 'ControlRight']));
  c.brake := k(['KeyB']);
  // (set again below by a pedal or throttle axis, or the autopilot; never left from the last frame)
  c.brakeLeft := 0;
  c.brakeRight := 0;
  c.throttleSet := JNull;
  c.starter := k(['KeyO']);
  // Z held: the jets' reversers (only on the ground, thrust levers closed)
  c.reverse := k(['KeyZ']);
  // Space held: a fighter's afterburners (bind.rs "boost")
  c.boost := k(['Space']);
  var extra := NewObj;
  extra.trim := ax(k(['Numpad1', 'End']), k(['Numpad7', 'Home']));
  extra.mixture := ax(k(['PageUp']), k(['PageDown']));
  extra.obs := ax(k(['BracketRight']), k(['BracketLeft']));
  extra.look := Arr([0, 0]);
  // a bound trim wheel's position, -1 (nose down) .. 1 (nose up); null: none
  extra.trimSet := JNull;
  // the touch controls, where the keys leave the controls (as a joystick's axes)
  var t := touch;
  if Truthy(t) then
  begin
    if (not Truthy(c.pitch)) and Truthy(t.pitch) then c.pitch := JNum(t.pitch);
    if (not Truthy(c.roll)) and Truthy(t.roll) then c.roll := JNum(t.roll);
    if (not Truthy(c.yaw)) and Truthy(t.yaw) then c.yaw := JNum(t.yaw);
    if (not Truthy(c.throttle)) and not SameValue(t.throttle, JNull) then c.throttleSet := t.throttle;
    if Truthy(t.brake) then c.brake := true;
  end;
  devices(c, extra);
  gamepad(c, extra);
  result := extra;
end;

procedure TUserInput.devices(c: TControls; extra: Variant);
begin
  var b := bindings;
  b.poll(getPads);
  var edges := b.takeEdges;
  var dk := DEFAULT_KEYS;
  for var i := 0 to ArrLen(edges) - 1 do
  begin
    var id := edges[i][0]; var down := Truthy(edges[i][1]);
    var code := dk[id];
    if not Truthy(code) then continue;
    if down then
    begin
      key(code);
      devKeys.add(code);
      padAim := false;
    end else devKeys.delete(code);
  end;
  // (a key held wins over a stick at rest: the axis only fills in where the keys are idle)
  var pitch := b.axis('pitch'); var roll := b.axis('roll'); var rud := b.axis('rudder');
  if (not SameValue(pitch, JNull)) and not Truthy(c.pitch) then c.pitch := JNum(pitch);
  if (not SameValue(roll, JNull)) and not Truthy(c.roll) then c.roll := JNum(roll);
  if (not SameValue(rud, JNull)) and not Truthy(c.yaw) then c.yaw := JNum(rud);
  var thr := b.axis('throttle');
  if (not SameValue(thr, JNull)) and not Truthy(c.throttle) then c.throttleSet := thr;
  var bl := b.axis('brake_left'); var br := b.axis('brake_right');
  if not SameValue(bl, JNull) then c.brakeLeft := Max(JNum(OrElse(c.brakeLeft, 0)), JNum(bl));
  if not SameValue(br, JNull) then c.brakeRight := Max(JNum(OrElse(c.brakeRight, 0)), JNum(br));
  extra.trimSet := b.axis('trim');
end;

function dz(v: Float): Float;
begin
  if Abs(v) < 0.08 then result := 0 else result := (v - MathSign(v) * 0.08) / 0.92;
end;

procedure TUserInput.gamepad(c: TControls; extra: Variant);
begin
  var pads := getPads;
  // (a pad with anything bound to it on the settings page is a device there instead)
  var p: Variant := Undefined;
  for var i := 0 to ArrLen(pads) - 1 do
  begin
    var g := pads[i];
    if Truthy(g) and SameValue(g.mapping, 'standard') and Truthy(g.connected) and not bindings.&uses(g.id) then
    begin
      p := g;
      break;
    end;
  end;
  if not Truthy(p) then exit;
  var prev := padPrev;
  var b := function (i: Integer): Boolean
    begin
      var x := p.buttons[i];
      result := (not IsNullish(x)) and Truthy(x.pressed);
    end;
  var bv := function (i: Integer): Float
    begin
      var x := p.buttons[i];
      if IsNullish(x) then result := 0 else result := JNum(Coalesce(x.value, 0));
    end;
  var was := lambda (i: Integer): Boolean => Truthy(prev[i]);
  var edge := lambda (i: Integer): Boolean => b(i) and not was(i);
  var y := b(3);
  var sx := dz(JNum(Coalesce(p.axes[0], 0))); var sy := dz(JNum(Coalesce(p.axes[1], 0)));
  if Truthy(sx) or Truthy(sy) then
  begin
    c.roll := sx;
    c.pitch := sy; // stick back (down on the pad) = nose up
  end;
  var rud := bv(7) - bv(6);
  if Abs(rud) > 0.05 then c.yaw := rud;
  if not y then
  begin
    if b(0) then c.throttle := 1;
    if b(1) then c.throttle := -1;
    if b(2) then c.brake := true;
    if edge(4) then pressed.push('flaps_up');
    if edge(5) then pressed.push('flaps_down');
    if edge(10) then pressed.push('gear');
    if edge(8) then pressed.push('camera');
    if edge(9) then pressed.push('pause');
    if edge(11) then pressed.push('view_reset');
  end else
  begin
    if edge(1) then pressed.push('parking_brake');
    if b(12) then extra.trim := -1;
    if b(13) then extra.trim := 1;
    if edge(10) then pressed.push('engines');
  end;
  var l0 := dz(JNum(Coalesce(p.axes[2], 0))); var l1 := dz(JNum(Coalesce(p.axes[3], 0)));
  extra.look := Arr([l0, l1]);
  // Looking or flying with the pad: the middle of the view aims at the
  // cockpit's controls (main.rs `pad_aim`), until the mouse moves again.
  var anyNew := false;
  for var i := 0 to ArrLen(p.buttons) - 1 do if Truthy(p.buttons[i].pressed) and not was(i) then anyNew := true;
  if Truthy(l0) or Truthy(l1) or Truthy(sx) or Truthy(sy) or anyNew then padAim := true;
  var np := NewArr;
  for var i := 0 to ArrLen(p.buttons) - 1 do np.push(p.buttons[i].pressed);
  padPrev := np;
end;

end.
