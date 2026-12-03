unit sw.apbar_ui;

// 1:1 port of NativeJS/src/apbar_ui.js
// The autopilot's controls on screen (port of apbar.rs), laid out as a mode
// control panel: a column for each thing it flies (the master, heading, the
// courses, altitude, vertical speed, speed and the sim rate). Each column has
// its mode button, green while it flies, outlined while armed, and under it
// the value it aims for, set with minus and plus (held to repeat), the wheel
// (Shift for big steps), or a click that takes what the aircraft is doing
// now. Y shows and hides it.
// JS hooks { action, ap, rate, rateLive, setRate, plane } are a TApBarHooks record.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.plane, sw.autopilot;

type
  TApBarHooks = record
    action: procedure(const id: String);
    ap: function: TAutopilot;
    rate: function: Float;
    rateLive: function: Float;
    setRate: procedure(d: Float);
    plane: function: TPlane;   // nil: none
  end;

  TApBar = class
  public
    h: TApBarHooks;
    el: Variant;
    rep: Variant;
    constructor Create(const hooks: TApBarHooks);
    function open: Boolean;
    procedure toggle; overload;
    procedure toggle(&on: Boolean); overload;
    // a value one step on (Shift: a big one)
    procedure step(const v: String; d: Float; big: Boolean);
    // a value set to what the aircraft is doing now
    procedure sync(const v: String);
    procedure update;
  end;

implementation

function FPM: Float; begin result := 196.85; end;
function KT: Float; begin result := 1.94384; end;
function FT: Float; begin result := 3.28084; end;

constructor TApBar.Create(const hooks: TApBarHooks);
begin
  h := hooks;
  el := JDoc.createElement('div');
  el.id := 'apbar';
  el.hidden := true;
  // columns: [id of the mode button's action, label, the value it sets or '']
  var ids: TStrArray := ['ap', 'ap_hdg', 'ap_nav', 'ap_apr', 'ap_alt', 'ap_vs', 'ap_at', 'warp'];
  var labels: TStrArray := ['AP', 'HDG', 'NAV', 'APR', 'ALT', 'VS', 'A/T', 'RATE'];
  var vals: TStrArray := ['', 'hdg', '', '', 'alt', 'vs', 'spd', 'rate'];
  var html := '';
  for var i := 0 to ids.Length - 1 do
  begin
    var v := vals[i];
    var val: String;
    if v <> '' then val := '<div class="ap-val" data-v="' + v + '"><button data-d="-1" aria-label="weniger">−</button><span data-show="' + v + '" title="Klick: aktueller Wert"></span><button data-d="1" aria-label="mehr">+</button></div>'
    else val := '<div class="ap-val empty"></div>';
    html := html + '<div class="ap-col"><button class="ap-key" data-a="' + ids[i] + '">' + labels[i] + '</button>' + val + '</div>';
  end;
  el.innerHTML := html;
  JDoc.body.appendChild(el);
  el.addEventListener('keydown', procedure (e: Variant) begin e.stopPropagation(); end);
  rep := JNull;
  el.addEventListener('pointerdown', procedure (e: Variant)
    begin
      e.stopPropagation();
      var b := e.target.closest('button[data-d]');
      if not Truthy(b) then exit;
      var v := JStr(b.parentElement.dataset.v);
      var d := JNum(b.dataset.d);
      var big := Truthy(e.shiftKey);
      step(v, d, big);
      ClearTimeout(rep);
      var go: procedure (wait: Float);
      go := procedure (wait: Float)
        begin
          rep := SetTimeout(procedure
            begin
              step(v, d, big);
              go(70);
            end, wait);
        end;
      go(400);
    end);
  var stop := procedure (e: Variant)
    begin
      ClearTimeout(rep);
      rep := JNull;
    end;
  var w := JWin;
  asm (@w).addEventListener('pointerup', @stop); (@w).addEventListener('pointercancel', @stop); end;
  el.addEventListener('click', procedure (e: Variant)
    begin
      var k := e.target.closest('button.ap-key');
      if Truthy(k) then
      begin
        h.action(JStr(k.dataset.a));
        exit;
      end;
      var s := e.target.closest('span[data-show]');
      if Truthy(s) then sync(JStr(s.dataset.show));
    end);
  var opts := NewObj;
  opts.passive := false;
  el.addEventListener('wheel', procedure (e: Variant)
    begin
      var vv := e.target.closest('.ap-val');
      if not Truthy(vv) then exit;
      var v := vv.dataset.v;
      if not Truthy(v) then exit;
      e.preventDefault();
      e.stopPropagation();
      var d: Float := -1;
      if JNum(e.deltaY) < 0 then d := 1;
      step(JStr(v), d, Truthy(e.shiftKey));
    end, opts);
end;

function TApBar.open: Boolean;
begin
  result := not Truthy(el.hidden);
end;

procedure TApBar.toggle;
begin
  toggle(not open);
end;

procedure TApBar.toggle(&on: Boolean);
begin
  el.hidden := not &on;
end;

procedure TApBar.step(const v: String; d: Float; big: Boolean);
begin
  var ap := h.ap();
  var bigK: Float;
  if v = 'hdg' then
  begin
    if big then bigK := 10 else bigK := 1;
    ap.hdg := FMod(FMod(Round(ap.hdg) + d * bigK, 360) + 360, 360);
  end
  else if v = 'alt' then
  begin
    if big then bigK := 1000 else bigK := 100;
    ap.alt := Max(Round((ap.alt * FT) / 100) * 100 + d * bigK, 0) / FT;
  end
  else if v = 'vs' then
  begin
    if big then bigK := 500 else bigK := 100;
    ap.vs := Min(Max(Round((ap.vs * FPM) / 100) * 100 + d * bigK, -6000), 6000) / FPM;
  end
  else if v = 'spd' then
  begin
    if big then bigK := 10 else bigK := 1;
    ap.spd := Max(Round(ap.spd * KT) + d * bigK, 40) / KT;
  end
  else if v = 'rate' then h.setRate(d);
end;

procedure TApBar.sync(const v: String);
begin
  var ap := h.ap();
  var p := h.plane();
  if p = nil then exit;
  var s := apState(p);
  if v = 'hdg' then ap.hdg := Round(FMod(FMod(s.hdg, 360) + 360, 360))
  else if v = 'alt' then ap.alt := (Round((s.alt * FT) / 100) * 100) / FT
  else if v = 'vs' then ap.vs := (Round((s.vs * FPM) / 100) * 100) / FPM
  else if v = 'spd' then ap.spd := Round(s.ias * KT) / KT;
end;

procedure TApBar.update;
begin
  if not open then exit;
  var ap := h.ap();
  var rate := h.rate();
  var live := h.rateLive();
  var lamp := NewObj;
  lamp.ap := ''; if ap.on then lamp.ap := 'on';
  lamp.ap_hdg := '';
  if ap.on and ((ap.lat = Lat.Hdg) or (((ap.lat = Lat.Nav) or (ap.lat = Lat.Apr)) and not ap.navCap)) then lamp.ap_hdg := 'on';
  lamp.ap_nav := '';
  if ap.on and (ap.lat = Lat.Nav) then begin if ap.navCap then lamp.ap_nav := 'on' else lamp.ap_nav := 'armed'; end;
  lamp.ap_apr := '';
  if ap.on and (ap.lat = Lat.Apr) then begin if ap.navCap then lamp.ap_apr := 'on' else lamp.ap_apr := 'armed'; end;
  lamp.ap_alt := '';
  if ap.on and ((ap.vert = Vert.Alt) or ((ap.vert = Vert.Vs) and ap.altCap)) then lamp.ap_alt := 'on'
  else if ap.on and (ap.vert = Vert.Vs) then lamp.ap_alt := 'armed';
  lamp.ap_vs := '';
  if ap.on and (ap.vert = Vert.Vs) and not ap.altCap then lamp.ap_vs := 'on'
  else if ap.on and (ap.vert = Vert.Gs) then lamp.ap_vs := 'on';
  lamp.ap_at := ''; if ap.at then lamp.ap_at := 'on';
  lamp.warp := '';
  if live > 1 then lamp.warp := 'on' else if rate > 1 then lamp.warp := 'armed';
  var keys := el.querySelectorAll('.ap-key');
  for var i := 0 to ArrLen(keys) - 1 do
  begin
    var b := keys[i];
    keys[i].className := 'ap-key ' + JStr(OrElse(lamp[JStr(b.dataset.a)], ''));
  end;
  var vs := Round(ap.vs * FPM);
  var show := NewObj;
  show.hdg := PadStart(IntToStr(Round(FMod(FMod(wrap(ap.hdg), 360) + 360, 360)) mod 360), 3, '0') + '°';
  show.alt := IntToStr(Round(ap.alt * FT)) + ' ft';
  var sg := '';
  if vs > 0 then sg := '+';
  show.vs := sg + IntToStr(vs);
  show.spd := IntToStr(Round(ap.spd * KT)) + ' kt';
  show.rate := JStr(rate) + '×';
  var spans := el.querySelectorAll('span[data-show]');
  for var i := 0 to ArrLen(spans) - 1 do
  begin
    var s := spans[i];
    var t := show[JStr(s.dataset.show)];
    if JStr(s.textContent) <> JStr(t) then s.textContent := t;
  end;
  var vsKey := el.querySelector('[data-a="ap_vs"]');
  if ap.on and (ap.vert = Vert.Gs) then vsKey.textContent := 'GS' else vsKey.textContent := 'VS';
end;

end.
