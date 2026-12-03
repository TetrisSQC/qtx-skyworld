unit sw.bindings;

// 1:1 port of NativeJS/src/bindings.js
// Control bindings (port of src/bind.rs, for the browser): the keyboard's keys
// moved to suit, and joysticks, rudder pedals and throttle quadrants through
// the Gamepad API (any device, laid out as "standard" or not). Kept in
// localStorage ('sw-bindings').
//
// - A key moved elsewhere is translated back to the key it stands for as it
//   comes in (`mapKey`), so the rest of the game (input, the cockpit's
//   hotspots via ACTION_KEYS) still speaks in the default keys.
// - An axis is bound by moving it the way that means "more": nose up, right
//   roll, right rudder, full throttle, brake pressed, trim nose up. Its sign
//   is learnt from that; `invert` flips it afterwards. Each axis has a dead
//   zone and, the centred ones, an expo curve (soft round the centre).
// - A device button does what the action's key does: pressed once, or held.
// - A standard-layout gamepad keeps the fixed flying layout (input
//   `gamepad`) unless something is bound to it here (Rust `uses(dev)`).
//
// Pure apart from `load`/`save` (localStorage). AXES, ACTIONS and the
// bindings (keys, axes, buttons) are JS objects (they go to JSON and the UI).

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TBindProc = procedure;

  TBindings = class
  public
    // action id -> its key now (null: none); only what differs from the default
    keys: Variant;
    // axis id -> { dev, name, code, sign, dead, expo, invert }
    axes: Variant;
    // action id -> { dev, name, code }
    buttons: Variant;
    _remap: Variant;
    // what is waiting to be bound: { kind: 'key'|'axis'|'button', id }
    capture: Variant;
    _baseline: Variant;
    _btnBase: Variant;
    _axisNow: Variant;
    _btnNow: Variant;
    _edges: Variant;
    _swallow: Variant;
    _storeKey: String;
    // called after every change (the settings page redraws, the store saves)
    onChange: TBindProc;
    onSaved: TBindProc;
    constructor Create;
    // The key an action is on now (null: none).
    function keyOf(const id: String): Variant;
    // The actions a key does now.
    function actionsOn(code: Variant): Variant;
    // An incoming key as the game should see it: the default key it stands
    // for, itself if untouched, null when it does nothing now.
    function mapKey(code: Variant): Variant;
    // Moves an action to a key; any other action on that key loses it.
    function setKey(const id: String; code: Variant): Boolean;
    // Takes the key off an action.
    procedure clearKey(const id: String);
    procedure resetKey(const id: String);
    procedure _tidy;
    // Whether anything is bound to a device (then a standard pad's fixed layout steps aside).
    function &uses(dev: Variant): Boolean;
    procedure startCapture(const kind, id: String);
    procedure cancelCapture;
    // A key pressed while capturing: bound, and swallowed (returns true).
    function captureKey(code: Variant): Boolean;
    // A device axis moved (-1..1).
    procedure axisEvent(dev, name, code: Variant; v: Float);
    // A device button pressed or let go.
    procedure buttonEvent(dev, name, code: Variant; down: Boolean);
    // Reads every connected device (navigator.getGamepads()).
    procedure poll(pads: Variant);
    // Device buttons pressed and let go since last asked: [action id, down].
    function takeEdges: Variant;
    // Whether a device button bound to the action is down now.
    function buttonHeld(const id: String): Boolean;
    // An axis's value now (see axisValue), or null when unbound or its device is gone.
    function axis(const id: String): Variant;
    // The raw value of an axis binding's device axis (for the settings page's bar).
    function rawAxis(const id: String): Variant;
    procedure setAxisOpt(const id: String; opt: Variant);
    procedure clearAxis(const id: String);
    procedure clearButton(const id: String);
    procedure resetAll;
    function json: Variant;
    function &read(j: Variant): TBindings;
    class function load(key: String = 'sw-bindings'): TBindings;
    procedure _changed;
  end;

// The flight axes a device axis can drive (bind.rs AxisAct; trim is web-only).
function AXES: Variant;
// The dead zone a new binding starts with (bind.rs default_dead).
function defaultDead(const id: String): Float;
// Everything a key or a device button can do, with its default key.
// `keyboard: false`: the keyboard may not move it. `hold`: works while held.
function ACTIONS: Variant;
function action(const id: String): Variant;
// The default key of each action (what the rest of the game reads).
function DEFAULT_KEYS: Variant;
// A key code as it is written on the key.
function keyName(code: Variant): String;
// The axis value an action reads, from a raw device value -1..1 (bind.rs `axis`).
function axisValue(def, b: Variant; raw: Float): Float;

implementation

var
  gAxes, gActions, gDefaultKeys, gKeyNames: Variant;

function AXES: Variant;
begin
  if not Truthy(gAxes) then
    asm
      @gAxes = Object.freeze([
        { id: 'pitch', label: 'Nicken', how: 'Knüppel ganz nach hinten ziehen (Nase hoch)', centred: true },
        { id: 'roll', label: 'Rollen', how: 'Knüppel ganz nach rechts drücken', centred: true },
        { id: 'rudder', label: 'Seitenruder', how: 'Rechtes Seitenruderpedal ganz treten', centred: true },
        { id: 'throttle', label: 'Gas', how: 'Gashebel ganz nach vorn schieben', centred: false },
        { id: 'brake_left', label: 'Linke Zehenbremse', how: 'Linke Zehenbremse ganz treten', centred: false },
        { id: 'brake_right', label: 'Rechte Zehenbremse', how: 'Rechte Zehenbremse ganz treten', centred: false },
        { id: 'trim', label: 'Trimmrad', how: 'Trimmrad ganz nach hinten drehen (schwanzlastig)', centred: true },
      ]);
    end;
  result := gAxes;
end;

function axisDef(const id: String): Variant;
begin
  var a := AXES;
  for var i := 0 to ArrLen(a) - 1 do if JStr(a[i].id) = id then exit(a[i]);
  result := Undefined;
end;

function defaultDead(const id: String): Float;
begin
  var d := axisDef(id);
  if Truthy(d) and Truthy(d.centred) then result := 0.05 else result := 0.02;
end;

function ACTIONS: Variant;
begin
  if not Truthy(gActions) then
    asm
      @gActions = Object.freeze([
        { id: 'pitch_down', key: 'KeyW', label: 'Nase runter', hold: true },
        { id: 'pitch_up', key: 'KeyS', label: 'Nase hoch', hold: true },
        { id: 'roll_left', key: 'KeyA', label: 'Rollen links', hold: true },
        { id: 'roll_right', key: 'KeyD', label: 'Rollen rechts', hold: true },
        { id: 'rudder_left', key: 'KeyQ', label: 'Seitenruder links', hold: true },
        { id: 'rudder_right', key: 'KeyE', label: 'Seitenruder rechts', hold: true },
        { id: 'throttle_up', key: 'ShiftLeft', label: 'Gas erhöhen', hold: true },
        { id: 'throttle_down', key: 'ControlLeft', label: 'Gas verringern', hold: true },
        { id: 'trim_down', key: 'Numpad7', label: 'Trimmung kopflastig', hold: true },
        { id: 'trim_up', key: 'Numpad1', label: 'Trimmung schwanzlastig', hold: true },
        { id: 'brakes', key: 'KeyB', label: 'Radbremsen', hold: true },
        { id: 'parking_brake', key: 'Period', label: 'Parkbremse' },
        { id: 'flaps_down', key: 'KeyF', label: 'Klappen eine Stufe aus' },
        { id: 'flaps_up', key: 'KeyV', label: 'Klappen eine Stufe ein' },
        { id: 'gear', key: 'KeyL', label: 'Fahrwerk' },
        { id: 'speedbrake', key: 'Slash', label: 'Störklappenhebel' },
        { id: 'canopy', key: 'Digit6', label: 'Kabinenhaube öffnen / schließen' },
        { id: 'reversers', key: 'KeyZ', label: 'Schubumkehr', hold: true },
        { id: 'boost', key: 'Space', label: 'Nachbrenner (Kampfjet)', hold: true },
        { id: 'engines', key: 'Digit1', label: 'Motor automatisch anlassen' },
        { id: 'engine_auto', key: 'F4', label: 'Motor anlassen / abstellen (F4)' },
        { id: 'master', key: 'Insert', label: 'Batterie-Hauptschalter' },
        { id: 'ignition', key: 'KeyI', label: 'Zündung (Magnete)' },
        { id: 'starter', key: 'KeyO', label: 'Anlasser', hold: true },
        { id: 'mixture_rich', key: 'PageUp', label: 'Gemisch reicher', hold: true },
        { id: 'mixture_lean', key: 'PageDown', label: 'Gemisch magerer', hold: true },
        { id: 'carb_heat', key: 'F7', label: 'Vergaservorwärmung' },
        { id: 'pitot_heat', key: 'F8', label: 'Pitotrohrheizung' },
        { id: 'anti_ice', key: 'F6', label: 'Enteisung (Flügel, Triebwerk, Scheibe)' },
        { id: 'obs_left', key: 'BracketLeft', label: 'OBS-Kurs links', hold: true },
        { id: 'obs_right', key: 'BracketRight', label: 'OBS-Kurs rechts', hold: true },
        { id: 'baro_qnh', key: 'KeyX', label: 'Höhenmesser auf QNH' },
        { id: 'heading_sync', key: 'KeyK', label: 'Kurskreisel auf Kompass' },
        { id: 'ap', key: 'F5', label: 'Autopilot ein / aus' },
        { id: 'ap_hdg', key: 'Digit7', label: 'Autopilot: Kurs (HDG)' },
        { id: 'ap_nav', key: 'Digit8', label: 'Autopilot: Navigation (NAV)' },
        { id: 'ap_apr', key: 'Digit9', label: 'Autopilot: Anflug (APR)' },
        { id: 'ap_alt', key: 'Digit0', label: 'Autopilot: Höhe halten (ALT)' },
        { id: 'ap_hdg_left', key: 'Minus', label: 'Autopilot: Kurs links' },
        { id: 'ap_hdg_right', key: 'Equal', label: 'Autopilot: Kurs rechts' },
        { id: 'ap_alt_down', key: 'Semicolon', label: 'Autopilot: Höhe tiefer' },
        { id: 'ap_alt_up', key: 'Quote', label: 'Autopilot: Höhe höher' },
        { id: 'ground', key: 'KeyG', label: 'Bodendienste (Pushback, Brücke, Tanken, Boarding)' },
        { id: 'ap_bar', key: 'KeyY', label: 'Autopilot-Leiste ein / aus' },
        { id: 'checklist', key: 'KeyN', label: 'Checkliste ein / aus' },
        { id: 'mouse_yoke', key: 'Backslash', label: 'Maus-Steuerhorn ein / aus (Zeiger = Knüppel, Rad = Gas)' },
        { id: 'warp', key: 'KeyT', label: 'Zeitraffer 1× / 2× / 4× / 8× / 16× (mit Autopilot)' },
        { id: 'nav_next', key: 'KeyJ', label: 'Nächste NAV-Station' },
        { id: 'nav_prev', key: 'KeyU', label: 'Vorherige NAV-Station' },
        { id: 'adf_next', key: 'Comma', label: 'Nächste ADF-Station' },
        { id: 'adf_prev', key: 'KeyM', label: 'Vorherige ADF-Station (Shift: Ton aus)' },
        { id: 'camera', key: 'KeyC', label: 'Kamera (außen / Cockpit)' },
        { id: 'hud', key: 'KeyH', label: 'HUD ein / aus' },
        { id: 'minimap', key: 'Backquote', label: 'Karte ein / aus' },
        { id: 'respawn', key: 'KeyR', label: 'Neustart' },
        { id: 'pause', key: 'KeyP', label: 'Pause / Menü' },
        { id: 'pause_menu', key: 'Escape', label: 'Menü (Esc)', keyboard: false },
      ]);
    end;
  result := gActions;
end;

function action(const id: String): Variant;
begin
  var a := ACTIONS;
  for var i := 0 to ArrLen(a) - 1 do if JStr(a[i].id) = id then exit(a[i]);
  result := JNull;
end;

function DEFAULT_KEYS: Variant;
begin
  if not Truthy(gDefaultKeys) then
  begin
    var o := NewObj;
    var a := ACTIONS;
    for var i := 0 to ArrLen(a) - 1 do o[JStr(a[i].id)] := a[i].key;
    gDefaultKeys := Frozen(o);
  end;
  result := gDefaultKeys;
end;

function keyNames: Variant;
begin
  if not Truthy(gKeyNames) then
  begin
    asm
      @gKeyNames = {
        ShiftLeft: 'Shift', ShiftRight: 'Shift rechts', ControlLeft: 'Strg', ControlRight: 'Strg rechts', AltLeft: 'Alt', AltRight: 'Alt Gr',
        MetaLeft: 'Cmd', MetaRight: 'Cmd rechts', Space: 'Leertaste', Enter: 'Enter', Backspace: '⌫', Tab: 'Tab', Escape: 'Esc',
        Insert: 'Einfg', Delete: 'Entf', Home: 'Pos1', 'End': 'Ende', PageUp: 'Bild ↑', PageDown: 'Bild ↓',
        ArrowUp: '↑', ArrowDown: '↓', ArrowLeft: '←', ArrowRight: '→', Period: '.', Comma: ',', Slash: '/', Backslash: String.fromCharCode(92),
        Semicolon: 'Ö', Quote: 'Ä', BracketLeft: 'Ü', BracketRight: '+', Minus: 'ß', Equal: '´', Backquote: '^', IntlBackslash: '<',
      };
    end;
  end;
  result := gKeyNames;
end;

function rxTest(const pattern: String; v: Variant): Boolean;
begin
  asm @result = new RegExp(@pattern).test(@v); end;
end;

function keyName(code: Variant): String;
begin
  if not Truthy(code) then exit('—');
  var fx := keyNames[code];
  if Truthy(fx) then exit(JStr(fx));
  var dl := Chr(36);
  if rxTest('^Key[A-Z]' + dl, code) then exit(JStr(code.slice(3)));
  if rxTest('^Digit\d' + dl, code) then exit(JStr(code.slice(5)));
  if rxTest('^Numpad', code) then exit('Num ' + JStr(code.slice(6)));
  result := JStr(code);
end;

function axisValue(def, b: Variant; raw: Float): Float;
begin
  var s1: Float := 1; if JNum(b.sign) < 0 then s1 := -1;
  var s2: Float := 1; if Truthy(b.invert) then s2 := -1;
  var v := raw * s1 * s2;
  var d := Min(Max(JNum(Coalesce(b.dead, defaultDead(JStr(def.id)))), 0), 0.5);
  if Truthy(def.centred) then
  begin
    var x: Float;
    if Abs(v) < d then x := 0 else x := (MathSign(v) * (Abs(v) - d)) / (1 - d);
    // expo: soft round the centre, the full travel still reaching 1
    var e := Min(Max(JNum(Coalesce(b.expo, 0)), 0), 1);
    x := MathSign(x) * ((1 - e) * Abs(x) + e * Pow(Abs(x), 3));
    exit(Max(-1, Min(1, x)));
  end;
  // one-ended (throttle, brakes): -1..1 -> 0..1, the dead zone at the idle end
  var f := Min(Max((v + 1) * 0.5, 0), 1);
  if f < d then result := 0 else result := (f - d) / (1 - d);
end;

function hasKey(o: Variant; const k: String): Boolean;
begin
  asm @result = (@k in @o); end;
end;

procedure delKey(o: Variant; k: Variant);
begin
  asm delete (@o)[@k]; end;
end;

function devKey(dev, code: Variant): String;
begin
  result := JStr(dev) + '|' + JStr(code);
end;

function copyMap(m: Variant): Variant;
begin
  asm @result = new Map(@m); end;
end;

{ TBindings }

constructor TBindings.Create;
begin
  keys := NewObj;
  axes := NewObj;
  buttons := NewObj;
  _remap := NewMap;
  capture := JNull;
  _baseline := NewMap;
  _axisNow := NewMap;
  _btnNow := NewMap;
  _edges := NewArr;
  onChange := nil;
end;

function TBindings.keyOf(const id: String): Variant;
begin
  if hasKey(keys, id) then result := keys[id]
  else result := Coalesce(DEFAULT_KEYS[id], JNull);
end;

function TBindings.actionsOn(code: Variant): Variant;
begin
  result := NewArr;
  var a := ACTIONS;
  for var i := 0 to ArrLen(a) - 1 do if SameValue(keyOf(JStr(a[i].id)), code) then result.push(a[i].id);
end;

function TBindings.mapKey(code: Variant): Variant;
begin
  if Truthy(_remap.has(code)) then result := _remap.get(code) else result := code;
end;

function TBindings.setKey(const id: String; code: Variant): Boolean;
begin
  var a := action(id);
  if (not Truthy(a)) or SameValue(a.keyboard, false) then exit(false);
  var all := ACTIONS;
  for var i := 0 to ArrLen(all) - 1 do
  begin
    var o := all[i];
    if (JStr(o.id) <> id) and (not SameValue(o.keyboard, false)) and SameValue(keyOf(JStr(o.id)), code) then keys[JStr(o.id)] := JNull;
  end;
  keys[id] := code;
  _tidy;
  result := true;
end;

procedure TBindings.clearKey(const id: String);
begin
  var a := action(id);
  if Truthy(a) and SameValue(a.keyboard, false) then exit;
  keys[id] := JNull;
  _tidy;
end;

procedure TBindings.resetKey(const id: String);
begin
  delKey(keys, id);
  _tidy;
end;

procedure TBindings._tidy;
begin
  var dk := DEFAULT_KEYS;
  for var id in ObjKeys(keys) do
    if (not Truthy(action(id))) or SameValue(keys[id], dk[id]) then delKey(keys, id);
  _remap.clear();
  var all := ACTIONS;
  for var i := 0 to ArrLen(all) - 1 do
  begin
    var a := all[i];
    if (not SameValue(a.keyboard, false)) and hasKey(keys, JStr(a.id)) and not Truthy(_remap.has(a.key)) then _remap.set(a.key, JNull);
  end;
  for var i := 0 to ArrLen(all) - 1 do
  begin
    var a := all[i];
    if (not SameValue(a.keyboard, false)) and Truthy(keys[JStr(a.id)]) then _remap.set(keys[JStr(a.id)], a.key);
  end;
  _changed;
end;

function TBindings.&uses(dev: Variant): Boolean;
begin
  for var k in ObjKeys(axes) do if SameValue(axes[k].dev, dev) then exit(true);
  for var k in ObjKeys(buttons) do if SameValue(buttons[k].dev, dev) then exit(true);
  result := false;
end;

procedure TBindings.startCapture(const kind, id: String);
begin
  _baseline := copyMap(_axisNow);
  _btnBase := copyMap(_btnNow);
  capture := NewObj;
  capture.kind := kind;
  capture.id := id;
  _changed;
end;

procedure TBindings.cancelCapture;
begin
  capture := JNull;
  _changed;
end;

function TBindings.captureKey(code: Variant): Boolean;
begin
  var c := capture;
  if (not Truthy(c)) or not SameValue(c.kind, 'key') then exit(false);
  capture := JNull;
  if SameValue(code, 'Escape') then _changed
  else if SameValue(code, 'Backspace') or SameValue(code, 'Delete') then clearKey(JStr(c.id))
  else setKey(JStr(c.id), code);
  result := true;
end;

procedure TBindings.axisEvent(dev, name, code: Variant; v: Float);
begin
  var k := devKey(dev, code);
  _axisNow.set(k, v);
  var c := capture;
  if IsNullish(c) or not SameValue(c.kind, 'axis') then exit;
  if not Truthy(_baseline.has(k)) then _baseline.set(k, v);
  var d := v - JNum(_baseline.get(k));
  if Abs(d) > 0.6 then
  begin
    for var a in ObjKeys(axes) do
      if SameValue(axes[a].dev, dev) and SameValue(axes[a].code, code) then delKey(axes, a);
    var id := JStr(c.id);
    var old := axes[id];
    var b := NewObj;
    b.dev := dev; b.name := name; b.code := code; b.sign := MathSign(d);
    if IsNullish(old) then
    begin
      b.dead := defaultDead(id);
      b.expo := 0;
    end else
    begin
      b.dead := Coalesce(old.dead, defaultDead(id));
      b.expo := Coalesce(old.expo, 0);
    end;
    b.invert := false;
    axes[id] := b;
    capture := JNull;
    _changed;
  end;
end;

procedure TBindings.buttonEvent(dev, name, code: Variant; down: Boolean);
begin
  var k := devKey(dev, code);
  var was := Truthy(_btnNow.get(k));
  _btnNow.set(k, down);
  if down = was then exit;
  var c := capture;
  if down and (not IsNullish(c)) and SameValue(c.kind, 'button') then
  begin
    for var a in ObjKeys(buttons) do
      if SameValue(buttons[a].dev, dev) and SameValue(buttons[a].code, code) then delKey(buttons, a);
    var b := NewObj;
    b.dev := dev; b.name := name; b.code := code;
    buttons[JStr(c.id)] := b;
    capture := JNull;
    // (the press that bound it does nothing, nor does letting it go)
    _swallow := k;
    _changed;
    exit;
  end;
  if (not down) and SameValue(_swallow, k) then
  begin
    _swallow := JNull;
    exit;
  end;
  for var id in ObjKeys(buttons) do
    if SameValue(buttons[id].dev, dev) and SameValue(buttons[id].code, code) then _edges.push(Arr([id, down]));
end;

procedure TBindings.poll(pads: Variant);
begin
  if not Truthy(pads) then exit;
  for var pi_ := 0 to ArrLen(pads) - 1 do
  begin
    var p := pads[pi_];
    if (not Truthy(p)) or (not Truthy(p.connected)) then continue;
    for var i := 0 to ArrLen(p.axes) - 1 do axisEvent(p.id, p.id, i, JNum(p.axes[i]));
    for var i := 0 to ArrLen(p.buttons) - 1 do buttonEvent(p.id, p.id, i, Truthy(p.buttons[i].pressed));
  end;
end;

function TBindings.takeEdges: Variant;
begin
  result := _edges;
  _edges := NewArr;
end;

function TBindings.buttonHeld(const id: String): Boolean;
begin
  var b := buttons[id];
  result := Truthy(b) and Truthy(_btnNow.get(devKey(b.dev, b.code)));
end;

function TBindings.axis(const id: String): Variant;
begin
  var b := axes[id];
  if not Truthy(b) then exit(JNull);
  var raw := _axisNow.get(devKey(b.dev, b.code));
  if IsUndef(raw) then result := JNull else result := axisValue(axisDef(id), b, JNum(raw));
end;

function TBindings.rawAxis(const id: String): Variant;
begin
  var b := axes[id];
  if Truthy(b) then result := Coalesce(_axisNow.get(devKey(b.dev, b.code)), JNull) else result := JNull;
end;

procedure TBindings.setAxisOpt(const id: String; opt: Variant);
begin
  if not Truthy(axes[id]) then exit;
  ObjAssign(axes[id], opt);
  _changed;
end;

procedure TBindings.clearAxis(const id: String);
begin
  delKey(axes, id);
  _changed;
end;

procedure TBindings.clearButton(const id: String);
begin
  delKey(buttons, id);
  _changed;
end;

procedure TBindings.resetAll;
begin
  keys := NewObj;
  axes := NewObj;
  buttons := NewObj;
  capture := JNull;
  _tidy;
end;

function TBindings.json: Variant;
begin
  result := NewObj;
  result.keys := ObjAssign(NewObj, keys);
  result.axes := JsonParse(JsonStringify(axes));
  result.buttons := JsonParse(JsonStringify(buttons));
end;

function isInt(v: Variant): Boolean;
begin
  asm @result = Number.isInteger(@v); end;
end;

function plusNum(v: Variant): Float;
begin
  asm @result = (+@v) || 0; end;
end;

function TBindings.&read(j: Variant): TBindings;
begin
  keys := NewObj;
  axes := NewObj;
  buttons := NewObj;
  var jk: Variant := NewObj; var ja: Variant := NewObj; var jb: Variant := NewObj;
  if not IsNullish(j) then
  begin
    jk := OrElse(j.keys, NewObj);
    ja := OrElse(j.axes, NewObj);
    jb := OrElse(j.buttons, NewObj);
  end;
  for var id in ObjKeys(jk) do
  begin
    var k := jk[id];
    var a := action(id);
    if Truthy(a) and (not SameValue(a.keyboard, false)) and (SameValue(k, JNull) or (JTypeOf(k) = 'string')) then keys[id] := k;
  end;
  for var id in ObjKeys(ja) do
  begin
    var b := ja[id];
    if (not Truthy(axisDef(id))) or IsNullish(b) or (JTypeOf(b.dev) <> 'string') or not isInt(b.code) then continue;
    var o := NewObj;
    o.dev := b.dev;
    o.name := OrElse(b.name, b.dev);
    o.code := b.code;
    if JNum(b.sign) < 0 then o.sign := -1 else o.sign := 1;
    o.dead := Min(Max(plusNum(b.dead), 0), 0.5);
    o.expo := Min(Max(plusNum(b.expo), 0), 1);
    o.invert := Truthy(b.invert);
    axes[id] := o;
  end;
  for var id in ObjKeys(jb) do
  begin
    var b := jb[id];
    if Truthy(action(id)) and (not IsNullish(b)) and (JTypeOf(b.dev) = 'string') and isInt(b.code) then
    begin
      var o := NewObj;
      o.dev := b.dev;
      o.name := OrElse(b.name, b.dev);
      o.code := b.code;
      buttons[id] := o;
    end;
  end;
  _tidy;
  result := Self;
end;

class function TBindings.load(key: String = 'sw-bindings'): TBindings;
begin
  var b := TBindings.Create;
  try
    var ls: Variant;
    asm @ls = localStorage; end;
    var s := ls.getItem(key);
    if Truthy(s) then b.&read(JsonParse(JStr(s)));
  except
  end;
  b._storeKey := key;
  b.onSaved := procedure
    begin
      try
        var ls: Variant;
        asm @ls = localStorage; end;
        ls.setItem(key, JsonStringify(b.json));
      except
      end;
    end;
  result := b;
end;

procedure TBindings._changed;
begin
  if Assigned(onSaved) then onSaved;
  if Assigned(onChange) then onChange;
end;

end.
