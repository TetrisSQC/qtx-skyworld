unit sw.controls_ui;

// 1:1 port of NativeJS/src/controls_ui.js
// The settings page's "Belegung" (port of the Controls tab of
// src/settings_ui.rs): every action's key, moved by pressing the new one;
// the joystick, pedal and throttle axes, bound by moving them, with a live
// bar, invert, dead zone and expo; device buttons for any action; reset.

interface

uses
  qtx.sysutils, sw.js, sw.bindings;

// Fill `el` with the bindings page. `bindings`: input.bindings (sw.bindings).
// Returns { refresh() } (a JS object).
function setupControlsUi(el: Variant; bindings: TBindings): Variant;

implementation

function esc(v: Variant): String;
begin
  var s := '';
  if not IsNullish(v) then s := JStr(v);
  result := StrReplace(StrReplace(StrReplace(StrReplace(StrReplace(s, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;'), '''', '&#39;');
end;

// a device's name, shorter (the Gamepad API's id carries vendor and product numbers)
function devName(id: Variant): String;
begin
  asm @result = String((@id) || '').replace(/\s*\((?:STANDARD GAMEPAD\s*)?Vendor:.*$/i, '').replace(/\s*\(.*?\)\s*$/, '').slice(0, 40) || 'Gerät'; end;
end;

function getPads: Variant;
begin
  asm @result = navigator.getGamepads ? navigator.getGamepads() : []; end;
end;

function capIs(cap: Variant; const kind, id: String): Boolean;
begin
  result := Truthy(cap) and (JStr(cap.kind) = kind) and (JStr(cap.id) = id);
end;

function setupControlsUi(el: Variant; bindings: TBindings): Variant;
var
  raf: Variant;
  render, tick, run: procedure;
  tickV: Variant;
  bd: TBindings;
begin
  if not Truthy(el) then
  begin
    result := O(['refresh', procedure begin end]);
    exit;
  end;
  bd := bindings;
  el.classList.add('bind-ui');
  raf := 0;

  render := procedure
    begin
      var cap := bd.capture;
      var pads := NewArr;
      var gp := getPads;
      for var i := 0 to ArrLen(gp) - 1 do
        if Truthy(gp[i]) and Truthy(gp[i].connected) then pads.push(gp[i]);
      var devs := '';
      if ArrLen(pads) > 0 then
        for var i := 0 to ArrLen(pads) - 1 do
        begin
          var p := pads[i];
          var std := '';
          if JStr(p.mapping) = 'standard' then std := ', Gamepad';
          devs := devs + '<li>' + esc(devName(p.id)) + ' <small>' + IntToStr(ArrLen(p.axes)) + ' Achsen, ' + IntToStr(ArrLen(p.buttons)) + ' Tasten' + std + '</small></li>';
        end
      else devs := '<li class="sub">Kein Gerät erkannt. Joystick anschließen und einmal eine Taste drücken.</li>';
      var axisRows := '';
      var ax := AXES;
      for var i := 0 to ArrLen(ax) - 1 do
      begin
        var a := ax[i];
        var aid := JStr(a.id);
        var b := bd.axes[aid];
        var waiting := capIs(cap, 'axis', aid);
        var opts := '';
        if Truthy(b) then
        begin
          var chk := '';
          if Truthy(b.invert) then chk := 'checked';
          var expo := '';
          if Truthy(a.centred) then expo := '<label class="bind-sl">Expo <input type="range" min="0" max="1" step="0.05" value="' + JStr(b.expo) + '" data-expo="' + aid + '"/></label>';
          opts := #10'        <label class="bind-chk"><input type="checkbox" data-inv="' + aid + '" ' + chk + '/> umkehren</label>'#10
            + '        <label class="bind-sl">Totzone <input type="range" min="0" max="0.3" step="0.01" value="' + JStr(b.dead) + '" data-dead="' + aid + '"/></label>'#10
            + '        ' + expo;
        end;
        var cell: String;
        if waiting then cell := '<i>' + esc(a.how) + ' …</i>'
        else if Truthy(b) then cell := esc(devName(b.name)) + ' · Achse ' + JStr(JNum(b.code) + 1)
        else cell := '<span class="sub">—</span>';
        var bar := '';
        if Truthy(b) then
        begin
          var c := '';
          if Truthy(a.centred) then c := 'c';
          bar := '<div class="bind-bar ' + c + '"><i data-bar="' + aid + '"></i></div>' + opts;
        end;
        var bl := 'Zuweisen';
        if waiting then bl := 'Abbrechen';
        var clr := '';
        if Truthy(b) then clr := '<button type="button" class="sw-btn ghost" data-axclr="' + aid + '" title="Löschen">×</button>';
        axisRows := axisRows + '<tr>'#10
          + '        <td>' + esc(a.&label) + '</td>'#10
          + '        <td>' + cell + #10
          + '          ' + bar + '</td>'#10
          + '        <td class="bind-btns"><button type="button" class="sw-btn ghost" data-axis="' + aid + '">' + bl + '</button>' + clr + '</td>'#10
          + '      </tr>';
      end;
      var keyRows := '';
      var acts := ACTIONS;
      for var i := 0 to ArrLen(acts) - 1 do
      begin
        var a := acts[i];
        var aid := JStr(a.id);
        var k := bd.keyOf(aid);
        var moved: Boolean;
        var keysObj := bd.keys;
        asm @moved = (@aid) in (@keysObj); end;
        var kw := capIs(cap, 'key', aid);
        var bw := capIs(cap, 'button', aid);
        var btn := bd.buttons[aid];
        var hold := '';
        if Truthy(a.hold) then hold := ' <small class="sub">(halten)</small>';
        var keyCell: String;
        if SameValue(a.keyboard, false) then keyCell := '<kbd>' + esc(keyName(k)) + '</kbd>'
        else
        begin
          var mv := ''; var wt := '';
          if moved then mv := 'moved';
          if kw then wt := 'wait';
          var inner: String;
          if kw then inner := 'Taste drücken … (Esc: abbrechen, ⌫: keine)' else inner := '<kbd>' + esc(keyName(k)) + '</kbd>';
          var rst := '';
          if moved then rst := '<button type="button" class="sw-btn ghost" data-keyrst="' + aid + '" title="Standard (' + esc(keyName(a.key)) + ')">↺</button>';
          keyCell := '<button type="button" class="bind-key ' + mv + ' ' + wt + '" data-key="' + aid + '">' + inner + '</button>' + rst;
        end;
        var bwt := '';
        if bw then bwt := 'wait';
        var binner: String;
        if bw then binner := 'Gerätetaste drücken …'
        else if Truthy(btn) then binner := esc(devName(btn.name)) + ' · Taste ' + JStr(JNum(btn.code) + 1)
        else binner := '<span class="sub">Gerätetaste</span>';
        var bclr := '';
        if Truthy(btn) then bclr := '<button type="button" class="sw-btn ghost" data-btnclr="' + aid + '" title="Löschen">×</button>';
        keyRows := keyRows + '<tr>'#10
          + '        <td>' + esc(a.&label) + hold + '</td>'#10
          + '        <td>' + keyCell + '</td>'#10
          + '        <td><button type="button" class="bind-key ' + bwt + '" data-btn="' + aid + '">' + binner + '</button>' + bclr + '</td>'#10
          + '      </tr>';
      end;
      el.innerHTML := #10'      <h3>Geräte</h3><ul class="bind-devs">' + devs + '</ul>'#10
        + '      <h3>Achsen</h3>'#10
        + '      <p class="sub">Zum Zuweisen die Achse in die angegebene Richtung bewegen. Ein Gamepad mit eigener Belegung hier verliert sein festes Standard-Layout.</p>'#10
        + '      <table class="bind-tab">' + axisRows + '</table>'#10
        + '      <h3>Tasten</h3>'#10
        + '      <p class="sub">Auf die Taste klicken und die neue drücken. Liegt sie schon auf einer anderen Aktion, verliert jene sie. Pfeiltasten, Pos1/Ende und Strg/Shift rechts bleiben zusätzlich, solange sie nicht neu vergeben sind.</p>'#10
        + '      <table class="bind-tab">' + keyRows + '</table>'#10
        + '      <div class="sw-mbtns"><button type="button" class="sw-btn ghost" id="bind-reset">Alles auf Standard</button></div>';
    end;

  // the live bars while the page is open, and the devices read while binding
  tick := procedure
    begin
      raf := 0;
      if (not Truthy(el.isConnected)) or Truthy(el.closest('[hidden]')) then
      begin
        if Truthy(bd.capture) then bd.cancelCapture;
        exit;
      end;
      bd.poll(getPads);
      var bars := el.querySelectorAll('[data-bar]');
      var ax := AXES;
      for var i := 0 to ArrLen(bars) - 1 do
      begin
        var bar := bars[i];
        var id := JStr(bar.dataset.bar);
        var v := bd.axis(id);
        var c := false;
        for var j := 0 to ArrLen(ax) - 1 do if JStr(ax[j].id) = id then begin c := Truthy(ax[j].centred); break; end;
        if SameValue(v, JNull) then continue;
        var vv := JNum(v);
        if c then
        begin
          bar.style.left := JStr(50 + Min(vv, 0) * 50) + '%';
          bar.style.width := JStr(Abs(vv) * 50) + '%';
        end
        else
        begin
          bar.style.left := '0';
          bar.style.width := JStr(vv * 100) + '%';
        end;
      end;
      raf := JWin.requestAnimationFrame(tickV);
    end;
  asm @tickV = @tick; end;
  run := procedure
    begin
      if not Truthy(raf) then raf := JWin.requestAnimationFrame(tickV);
    end;

  el.addEventListener('click', procedure (e: Variant)
    begin
      var t := e.target.closest('button');
      if not Truthy(t) then exit;
      var d := t.dataset;
      var cap := bd.capture;
      if Truthy(d.axis) then
      begin
        if capIs(cap, 'axis', JStr(d.axis)) then bd.cancelCapture else bd.startCapture('axis', JStr(d.axis));
      end
      else if Truthy(d.key) then
      begin
        if capIs(cap, 'key', JStr(d.key)) then bd.cancelCapture else bd.startCapture('key', JStr(d.key));
      end
      else if Truthy(d.btn) then
      begin
        if capIs(cap, 'button', JStr(d.btn)) then bd.cancelCapture else bd.startCapture('button', JStr(d.btn));
      end
      else if Truthy(d.keyrst) then bd.resetKey(JStr(d.keyrst))
      else if Truthy(d.axclr) then bd.clearAxis(JStr(d.axclr))
      else if Truthy(d.btnclr) then bd.clearButton(JStr(d.btnclr))
      else if JStr(t.id) = 'bind-reset' then bd.resetAll;
      run();
    end);
  el.addEventListener('input', procedure (e: Variant)
    begin
      var d := e.target.dataset;
      if Truthy(d.dead) then bd.axes[d.dead].dead := JNum(e.target.value);
      if Truthy(d.expo) then bd.axes[d.expo].expo := JNum(e.target.value);
      if (Truthy(d.dead) or Truthy(d.expo)) and Assigned(bd.onSaved) then bd.onSaved();
    end);
  el.addEventListener('change', procedure (e: Variant)
    begin
      var d := e.target.dataset;
      if Truthy(d.inv) then bd.setAxisOpt(JStr(d.inv), O(['invert', e.target.checked]));
    end);
  // keep the page in step: redraw on every change (a capture done, a reset)
  var prev := bd.onChange;
  bd.onChange := procedure
    begin
      if Assigned(prev) then prev();
      render();
    end;
  JWin.addEventListener('gamepadconnected', procedure begin render(); run(); end);
  var renderV: Variant;
  asm @renderV = @render; end;
  JWin.addEventListener('gamepaddisconnected', renderV);
  // start the live loop whenever the page is shown
  var target := el.closest('.sw-pane');
  if not Truthy(target) then target := JDoc.body;
  var mo := procedure
    begin
      if not Truthy(el.closest('[hidden]')) then
      begin
        render();
        run();
      end;
    end;
  asm new MutationObserver(@mo).observe(@target, { attributes: true, subtree: true, attributeFilter: ['hidden'] }); end;
  render();
  result := O(['refresh', renderV]);
end;

end.
