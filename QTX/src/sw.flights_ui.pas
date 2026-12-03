unit sw.flights_ui;

// 1:1 port of NativeJS/src/flights_ui.js
// Saved flights and the replay in the menu (flightsave.rs, replay.rs pages):
// a card "Flüge & Wiedergabe" on the home page opens a pane to save the
// flight now, load or delete a saved one, and watch the last half hour
// again; the replay bar at the bottom while it plays.
// The pane's hooks stay a JS object: flying() -> bool; save(name) -> error
// text or ''; load(saved); replaySpan() -> [a, b] | null; replay(); defaultName?().

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.ui, sw.flightsave, sw.replay;

// returns { fill } (a JS object), or null when there is no menu / the pane exists
function setupFlightsPane(hooks: Variant): Variant;

type
  // The bar at the bottom while the replay plays. hooks: exit(flyFromHere) (a JS object).
  TReplayBar = class
  public
    hooks: Variant;
    el: Variant;
    pb: TPlayback;
    span: Variant;
    constructor Create(ahooks: Variant);
    procedure show(apb: TPlayback);
    procedure update(aspan: Variant);
  end;

implementation

function flEsc(v: Variant): String;
begin
  result := StrReplace(StrReplace(StrReplace(StrReplace(JStr(v), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;');
end;

function mmss(s: Float): String;
begin
  result := IntToStr(Floor(s / 60)) + ':' + PadStart(IntToStr(Floor(FMod(s, 60))), 2, '0');
end;

function deDate(unix: Variant): String;
begin
  asm @result = new Date(@unix).toLocaleString('de-DE', { dateStyle: 'short', timeStyle: 'short' }); end;
end;

function setupFlightsPane(hooks: Variant): Variant;
var
  pane: Variant;
  fill: procedure;

  function dl(const id: String): Variant;
  begin
    result := pane.querySelector('#' + id);
  end;

  function defName: Variant;
  begin
    if Truthy(hooks.defaultName) then result := hooks.defaultName() else result := Undefined;
  end;

begin
  result := JNull;
  var menu := JDoc.getElementById('menu');
  var cards := menu.querySelector('.sw-cards');
  if (not Truthy(cards)) or Truthy(menu.querySelector('[data-pane="flights"]')) then exit;
  var card := JDoc.createElement('button');
  card.type := 'button';
  card.className := 'sw-card';
  card.dataset.go := 'flights';
  card.innerHTML := '<span data-icon="replay"></span><span class="t"><b>Flüge &amp; Wiedergabe</b><small id="flights-sub">Speichern, laden, ansehen</small></span><span data-icon="chev"></span>';
  icons(card);
  cards.insertBefore(card, cards.querySelector('[data-go="career"]'));
  pane := JDoc.createElement('div');
  pane.className := 'sw-pane';
  pane.dataset.pane := 'flights';
  pane.hidden := true;
  var back := menu.querySelector('[data-pane="missions"] .sw-back');
  var backHtml: String;
  if Truthy(back) then backHtml := StrReplace(JStr(back.outerHTML), 'data-go="missions"', 'data-go="home"')
  else backHtml := '<button type="button" class="sw-back" data-go="home">‹</button>';
  pane.innerHTML := #10'    <div class="sw-pane-head">' + backHtml + '<h2>Flüge &amp; Wiedergabe</h2></div>'#10
    + '    <div class="fl-body">'#10
    + '      <section class="fl-box" id="fl-now">'#10
    + '        <h3>Dieser Flug</h3>'#10
    + '        <div class="fl-row"><input id="fl-name" maxlength="60" placeholder="Name des Flugs" /><button type="button" class="sw-btn" id="fl-save">Speichern</button></div>'#10
    + '        <p class="fl-note" id="fl-note"></p>'#10
    + '        <div class="fl-row"><button type="button" class="sw-btn ghost" id="fl-replay">Wiedergabe ansehen</button><span class="fl-note" id="fl-span"></span></div>'#10
    + '      </section>'#10
    + '      <section class="fl-box"><h3>Gespeicherte Flüge</h3><div id="fl-list" class="fl-list"></div></section>'#10
    + '    </div>';
  menu.querySelector('.sw-left').appendChild(pane);
  fill := procedure
    begin
      var fly := Truthy(hooks.flying());
      dl('fl-now').classList.toggle('off', not fly);
      dl('fl-save').disabled := not fly;
      var sp := hooks.replaySpan();
      dl('fl-replay').disabled := (not fly) or not Truthy(sp);
      if Truthy(sp) then dl('fl-span').textContent := 'die letzten ' + mmss(JNum(sp[1]) - JNum(sp[0])) + ' min'
      else if fly then dl('fl-span').textContent := 'noch nichts aufgezeichnet'
      else dl('fl-span').textContent := 'erst im Flug';
      if not Truthy(dl('fl-name').value) then dl('fl-name').value := OrElse(defName, '');
      var l := listFlights;
      var n := ArrLen(l);
      if n > 0 then
      begin
        var html := '';
        for var i := 0 to n - 1 do
        begin
          var f := l[i];
          var where: String;
          if Truthy(f.onGround) then where := 'am Boden'
          else where := IntToStr(Round((Hypot3(JNum(f.pos[0]), JNum(f.pos[1]), JNum(f.pos[2])) - 6371008.8) / 0.3048)) + ' ft';
          html := html + '<div class="fl-item"><div><b>' + flEsc(f.name) + '</b><small>' + flEsc(deDate(f.unix)) + ' · ' + flEsc(f.aircraft) + ' · ' + where
            + '</small></div><button type="button" class="sw-btn" data-load="' + IntToStr(i) + '">Laden</button><button type="button" class="sw-btn ghost" data-del="' + IntToStr(i) + '" aria-label="Löschen">✕</button></div>';
        end;
        dl('fl-list').innerHTML := html;
      end
      else dl('fl-list').innerHTML := '<p class="fl-note">Noch keine gespeicherten Flüge.</p>';
      var names := NewArr;
      for var i := 0 to n - 1 do names.push(l[i].name);
      dl('fl-list').dataset.flights := JsonStringify(names);
    end;
  pane.addEventListener('click', procedure (e: Variant)
    begin
      var l := listFlights;
      var t := e.target.closest('button');
      if not Truthy(t) then exit;
      if JStr(t.id) = 'fl-save' then
      begin
        var name := Trim(JStr(dl('fl-name').value));
        if name = '' then name := JStr(OrElse(defName, 'Flug'));
        var err := hooks.save(name);
        if Truthy(err) then dl('fl-note').textContent := err else dl('fl-note').textContent := 'Gespeichert: ' + name;
        fill();
      end
      else if JStr(t.id) = 'fl-replay' then hooks.replay()
      else if not IsUndef(t.dataset.load) then hooks.load(l[Round(JNum(t.dataset.load))])
      else if not IsUndef(t.dataset.del) then
      begin
        deleteFlight(JStr(l[Round(JNum(t.dataset.del))].name));
        fill();
      end;
    end);
  var onMut := procedure
    begin
      if not Truthy(pane.hidden) then fill();
    end;
  asm new MutationObserver(@onMut).observe(@pane, { attributes: true, attributeFilter: ['hidden'] }); end;
  var r := NewObj;
  asm (@r).fill = @fill; end;
  result := r;
end;

// ---------------------------------------------------------------- the replay bar

constructor TReplayBar.Create(ahooks: Variant);
begin
  hooks := ahooks;
  el := JDoc.createElement('div');
  el.id := 'replay';
  el.hidden := true;
  var speeds: TFloatArray := [0.25, 0.5, 1, 2, 4];
  var names: TStrArray := ['0,25', '0,5', '1', '2', '4'];
  var sb := '';
  for var i := 0 to 4 do sb := sb + '<button data-s="' + JStr(speeds[i]) + '">' + names[i] + '×</button>';
  el.innerHTML := '<b>WIEDERGABE</b><span id="rp-t"></span><button data-a="play" id="rp-play">❚❚</button>'#10
    + '      ' + sb + #10
    + '      <input type="range" id="rp-pos" min="0" max="1000" value="1000" />'#10
    + '      <button data-a="exit">Beenden</button><button data-a="fly" class="fly">Von hier fliegen</button>';
  JDoc.body.appendChild(el);
  el.addEventListener('pointerdown', procedure (e: Variant) begin e.stopPropagation(); end);
  el.addEventListener('keydown', procedure (e: Variant) begin e.stopPropagation(); end);
  pb := nil;
  span := JNull;
  el.addEventListener('click', procedure (e: Variant)
    begin
      var b := e.target.closest('button');
      if (not Truthy(b)) or (pb = nil) then exit;
      if Truthy(b.dataset.s) then pb.speed := JNum(b.dataset.s)
      else if JStr(b.dataset.a) = 'play' then
      begin
        if Truthy(span) and (pb.t >= JNum(span[1]) - 0.01) then pb.t := JNum(span[0]);
        pb.paused := not pb.paused;
      end
      else if JStr(b.dataset.a) = 'exit' then begin var hk := hooks; asm (@hk).exit(false); end; end
      else if JStr(b.dataset.a) = 'fly' then begin var hk := hooks; asm (@hk).exit(true); end; end;
    end);
  el.querySelector('#rp-pos').addEventListener('input', procedure (e: Variant)
    begin
      if (pb = nil) or not Truthy(span) then exit;
      var a := JNum(span[0]); var c := JNum(span[1]);
      pb.t := a + (c - a) * (JNum(e.target.value) / 1000);
    end);
end;

procedure TReplayBar.show(apb: TPlayback);
begin
  pb := apb;
  el.hidden := apb = nil;
end;

procedure TReplayBar.update(aspan: Variant);
begin
  if (pb = nil) or not Truthy(aspan) then exit;
  span := aspan;
  var a := JNum(span[0]); var c := JNum(span[1]);
  el.querySelector('#rp-t').textContent := '−' + mmss(Max(c - pb.t, 0));
  if pb.paused then el.querySelector('#rp-play').textContent := '▶' else el.querySelector('#rp-play').textContent := '❚❚';
  var bs := el.querySelectorAll('[data-s]');
  for var i := 0 to ArrLen(bs) - 1 do bs[i].classList.toggle('on', Abs(JNum(bs[i].dataset.s) - pb.speed) < 1e-6);
  var r := el.querySelector('#rp-pos');
  if not SameValue(JDoc.activeElement, r) then r.value := IntToStr(Round(((pb.t - a) / Max(c - a, 1e-6)) * 1000));
end;

end.
