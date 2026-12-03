unit sw.ground_ui;

// 1:1 port of NativeJS/src/ground_ui.js
// The ground services panel (ground.rs ground_page): pushback, jet bridge or
// stairs, fuel, boarding and baggage. G opens and closes it.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.plane, sw.ground;

type
  // onAct(action) -> message (a string, or null / undefined)
  TGroundActFn = function(const a: String): Variant;

  TGroundPanel = class
  public
    onAct: TGroundActFn;
    el: Variant;
    key, msg: String;
    constructor Create(aonAct: TGroundActFn);
    function open: Boolean;
    procedure toggle; overload;
    procedure toggle(&on: Boolean); overload;
    procedure say(m: Variant);
    procedure update(p: TPlane; g: TGroundServices);
  end;

implementation

constructor TGroundPanel.Create(aonAct: TGroundActFn);
begin
  onAct := aonAct;
  el := JDoc.createElement('div');
  el.id := 'groundsvc';
  el.hidden := true;
  JDoc.body.appendChild(el);
  el.addEventListener('pointerdown', procedure (e: Variant) begin e.stopPropagation(); end);
  el.addEventListener('click', procedure (e: Variant)
    begin
      var b := e.target.closest('button[data-a]');
      if not Truthy(b) then exit;
      var r := onAct(JStr(b.dataset.a));
      if Truthy(r) then msg := JStr(r) else msg := '';
      key := '';
    end);
  key := '';
  msg := '';
end;

function TGroundPanel.open: Boolean;
begin
  result := not Truthy(el.hidden);
end;

procedure TGroundPanel.toggle;
begin
  toggle(not open);
end;

procedure TGroundPanel.toggle(&on: Boolean);
begin
  el.hidden := not &on;
  key := '';
end;

procedure TGroundPanel.say(m: Variant);
begin
  if Truthy(m) then
  begin
    msg := JStr(m);
    key := '';
  end;
end;

// a value as JS's Array.join writes it (null / undefined: empty)
function jv(v: Variant): String;
begin
  if IsNullish(v) then result := '' else result := JStr(v);
end;

function bs(b: Boolean): String;
begin
  if b then result := 'true' else result := 'false';
end;

function btn(const a, lbl: String; &on, dis: Boolean): String;
begin
  var cl := '';
  if &on then cl := 'on';
  var d := '';
  if dis then d := 'disabled';
  result := '<button data-a="' + a + '" class="' + cl + '" ' + d + '>' + lbl + '</button>';
end;

procedure TGroundPanel.update(p: TPlane; g: TGroundServices);
begin
  if not open then exit;
  var spec := p.spec;
  var big := TGroundServices.big(spec);
  var stopped := p.onGround and (Hypot3(p.vel[0], p.vel[1], p.vel[2]) < 0.5);
  var full := Max(JNum(spec.fuelKg), 1);
  var push := g.push;
  var hasPush := Truthy(push);
  var steerS, goneN: Variant;
  if IsNullish(push) then steerS := Undefined else steerS := push.steer;
  if IsNullish(push) then goneN := 0 else goneN := Coalesce(push.gone, 0);
  var nk := bs(p.onGround) + '|' + bs(stopped) + '|' + bs(hasPush) + '|' + jv(steerS) + '|' + IntToStr(Round(JNum(goneN))) + '|' + bs(g.bridgeOn) + '|'
    + IntToStr(Round(g.bridge * 20)) + '|' + bs(g.stairs) + '|' + bs(g.baggage) + '|' + jv(g.fuelTo) + '|' + jv(g.boardTo) + '|'
    + IntToStr(Round(p.fuel)) + '|' + IntToStr(Round(p.payload)) + '|' + msg;
  if nk = key then exit;
  key := nk;
  var h := '<div class="gs-head"><b>Bodendienste</b></div>';
  if not p.onGround then
    h := h + '<p class="gs-note">Die Bodendienste kommen zu einem Flugzeug am Boden.</p>'
  else
  begin
    h := h + '<div class="gs-tile"><span class="gs-tag">Pushback</span>';
    if hasPush then
    begin
      var st := JNum(push.steer);
      var hold := '';
      if Truthy(push.stopped) then hold := ' · hält an';
      h := h + '<p class="gs-note">Schiebt zurück: ' + IntToStr(Round(JNum(push.gone))) + ' m' + hold + '</p><div class="gs-row">'
        + btn('left', 'Heck links', st < 0, false) + btn('straight', 'Gerade', st = 0, false) + btn('right', 'Heck rechts', st > 0, false) + btn('stop', 'Stopp', false, false) + '</div>';
    end
    else h := h + '<div class="gs-row">' + btn('push', 'Pushback anfordern', false, not stopped) + '</div>';
    h := h + '</div><div class="gs-grid"><div class="gs-tile">';
    if big then h := h + '<span class="gs-tag">Fluggastbrücke</span>' else h := h + '<span class="gs-tag">Treppe</span>';
    if big then
    begin
      var state := 'Geparkt';
      if g.bridge >= 1 then state := 'An der Tür' else if g.bridge > 0 then state := 'Fährt …';
      var bl := 'Anschließen';
      if g.bridgeOn then bl := 'Einfahren';
      h := h + '<p class="gs-note">' + state + '</p><div class="gs-row">' + btn('bridge', bl, g.bridgeOn, not stopped) + '</div>';
    end;
    var sl := 'Treppe';
    if g.stairs then sl := 'Treppe weg';
    h := h + '<div class="gs-row">' + btn('stairs', sl, g.stairs, not stopped) + '</div></div>';
    h := h + '<div class="gs-tile"><span class="gs-tag">Kraftstoff</span><p class="gs-note">' + IntToStr(Round(p.fuel)) + ' kg · ' + IntToStr(Round((p.fuel / full) * 100)) + ' %</p><div class="gs-row">';
    var fa: TStrArray := ['f50', 'f75', 'f100'];
    var fk: TFloatArray := [0.5, 0.75, 1];
    var fl: TStrArray := ['50 %', '75 %', '100 %'];
    for var i := 0 to 2 do
      h := h + btn(fa[i], fl[i], (not IsNullish(g.fuelTo)) and (Abs(JNum(g.fuelTo) - full * fk[i]) < 1), not stopped);
    h := h + '</div></div></div>';
    h := h + '<div class="gs-tile"><span class="gs-tag">Boarding und Gepäck</span><p class="gs-note">Zuladung ' + IntToStr(Round(p.payload)) + ' kg · höchstens '
      + IntToStr(Round(JNum(spec.payload[1]))) + ' kg</p><div class="gs-row">'
      + btn('board', 'Einsteigen', (not IsNullish(g.boardTo)) and (JNum(g.boardTo) > p.payload - 1), not stopped)
      + btn('deboard', 'Aussteigen', false, not stopped) + btn('bags', 'Gepäck', g.baggage, not stopped) + '</div></div>';
    if (not stopped) and not hasPush then h := h + '<p class="gs-note">Anhalten, damit die Dienste kommen.</p>';
  end;
  if msg <> '' then h := h + '<p class="gs-msg">' + msg + '</p>';
  el.innerHTML := h;
end;

end.
