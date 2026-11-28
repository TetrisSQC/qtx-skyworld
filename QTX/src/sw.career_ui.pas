unit sw.career_ui;

// 1:1 port of NativeJS/src/career_ui.js
// The career pane (sw.career): profile and licence, totals, licences, aircraft,
// badges, the logbook, export / import / reset. Also the home card's subtitle
// and the licence in the pilot chip.
// JS setupCareer({ $, career, pilot, setPilot }) takes them as parameters here:
// dollar(id) -> element, pilot() -> name, setPilot(name) (JS functions).

interface

uses
  qtx.sysutils, sw.js, sw.career;

// wire the pane; returns { refresh(), summary() } (a JS object)
function setupCareer(dollar: Variant; career: TCareer; pilot, setPilot: Variant): Variant;

implementation

const
  MEDAL = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 2l2.5 6M16 2l-2.5 6"/><circle cx="12" cy="15" r="6"/><path d="M12 12l1 2 2 .3-1.5 1.4.4 2.1-1.9-1-1.9 1 .4-2.1L9 14.3l2-.3z" fill="currentColor" stroke-width="1"/></svg>';
  USER_SVG = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="8" r="4"/><path d="M4 21c0-4.4 3.6-7 8-7s8 2.6 8 7"/></svg>';

function esc(v: Variant): String;
begin
  var s := '';
  if not IsNullish(v) then s := JStr(v);
  result := StrReplace(StrReplace(StrReplace(StrReplace(StrReplace(s, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;'), '''', '&#39;');
end;

function num(v: Variant; d: Integer = 0): String;
begin
  asm @result = Number((@v) || 0).toLocaleString('de-DE', { maximumFractionDigits: @d, minimumFractionDigits: @d }); end;
end;

function hours(s: Variant): String;
begin
  result := num(JNum(OrElse(s, 0)) / 3600, 1);
end;

function dateOf(iso: Variant): String;
begin
  asm
    const d = new Date(@iso);
    @result = Number.isNaN(d.getTime()) ? '–' : d.toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit', year: '2-digit' });
  end;
end;

function clockOf(iso: Variant): String;
begin
  asm
    const d = new Date(@iso);
    @result = Number.isNaN(d.getTime()) ? '' : d.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' });
  end;
end;

function boxProc(p: procedure): Variant;
begin
  asm @result = @p; end;
end;

function setupCareer(dollar: Variant; career: TCareer; pilot, setPilot: Variant): Variant;
var
  body, msg, confirm, fileEl: Variant;
  cr: TCareer;
  say: procedure (const t: String; bad: Boolean);
  refresh, summary: procedure;
begin
  cr := career;
  body := CallFn(dollar, 'cr-body'); msg := CallFn(dollar, 'cr-msg'); confirm := CallFn(dollar, 'cr-confirm');
  say := procedure (const t: String; bad: Boolean)
    begin
      msg.textContent := t;
      msg.classList.toggle('bad', bad);
    end;

  var header := function: String
    begin
      var L := cr.licence;
      var crit: String;
      if Assigned(L.next) then
      begin
        crit := '';
        for var i := 0 to L.crit.Length - 1 do
        begin
          var c := L.crit[i];
          if i > 0 then crit := crit + ' · ';
          crit := crit + c.&label + ' ' + c.fmt(Min(c.cur, c.goal)) + ' / ' + c.fmt(c.goal);
        end;
      end
      else crit := 'Alle Lizenzen erreicht.';
      var nx: String;
      if Assigned(L.next) then nx := 'Nächste Stufe: <b>' + esc(L.next.title) + '</b>' else nx := 'Höchste Stufe';
      result := '<section class="cr-prof">'#10
        + '      <div class="cr-avatar">' + USER_SVG + '</div>'#10
        + '      <div class="cr-who"><small>Pilot</small><b>' + esc(CallFn(pilot)) + '</b><span class="h-badge ok">' + esc(L.lic.short) + ' · ' + esc(L.lic.title) + '</span></div>'#10
        + '      <div class="cr-next">'#10
        + '        <small>' + nx + '</small>'#10
        + '        <div class="cr-bar"><i style="width:' + JStr(MathRound(L.frac * 100)) + '%"></i></div>'#10
        + '        <small>' + esc(crit) + '</small>'#10
        + '      </div>'#10
        + '    </section>';
    end;

  var tiles := function: String
    begin
      var t := cr.totals;
      var done := ObjKeys(cr.d.missions).Length;
      var best: String;
      if SameValue(t.bestFpm, JNull) then best := '–' else best := num(t.bestFpm) + ' fpm';
      var list: TStrArray := [
        hhmmDur(t.airS), 'Flugzeit (h:mm)',
        hhmmDur(t.blockS), 'Blockzeit',
        num(t.flights), 'Flüge',
        num(t.landings), 'Landungen',
        best, 'Beste Landung',
        num(t.distNm) + ' NM', 'Strecke',
        num(ArrLen(t.airports)), 'Flughäfen besucht',
        num(done), 'Missionen geschafft'];
      result := '<div class="cr-tiles">';
      for var i := 0 to 7 do result := result + '<div class="cr-tile"><b>' + esc(list[2 * i]) + '</b><small>' + esc(list[2 * i + 1]) + '</small></div>';
      result := result + '</div>';
    end;

  var licences := function: String
    begin
      var L := cr.licence;
      var t := cr.totals;
      result := '<h3>Lizenzen</h3><div class="cr-lics">';
      var ls := LICENCES;
      for var i := 0 to ls.Length - 1 do
      begin
        var lc := ls[i];
        var cls: String;
        if i <= L.i then cls := 'on' else if i = L.i + 1 then cls := 'next' else cls := 'off';
        var f: Float;
        if i <= L.i then f := 1 else f := fraction(lc.req(t, cr.d));
        var bar := '';
        if cls <> 'on' then bar := '<div class="cr-bar thin"><i style="width:' + JStr(MathRound(f * 100)) + '%"></i></div>';
        result := result + '<div class="cr-lic ' + cls + '" title="' + esc(lc.desc) + '"><b>' + esc(lc.short) + '</b><span>' + esc(lc.title) + '</span><small>' + esc(lc.desc) + '</small>' + bar + '</div>';
      end;
      result := result + '</div>';
    end;

  var aircraft := function: String
    begin
      var rows: Variant;
      var ba := cr.totals.byAircraft;
      asm @rows = Object.entries(@ba).sort((a, b) => b[1].airS - a[1].airS); end;
      if ArrLen(rows) = 0 then exit('');
      result := '<h3>Flugzeuge</h3><div class="cr-types">';
      for var i := 0 to ArrLen(rows) - 1 do
      begin
        var a := rows[i][1];
        result := result + '<div><span>' + esc(a.name) + '</span><b>' + hhmmDur(a.airS) + ' h</b><small>' + num(a.landings) + ' Ldg. · ' + num(a.flights) + ' Flüge</small></div>';
      end;
      result := result + '</div>';
    end;

  var badges := function: String
    begin
      var t := cr.totals;
      var bs := BADGES;
      var got := 0;
      for var b in bs do if Truthy(cr.d.earned[b.id]) then got := got + 1;
      result := '<h3>Abzeichen <span class="cr-count">' + IntToStr(got) + ' / ' + IntToStr(bs.Length) + '</span></h3><div class="cr-badges">';
      for var b in bs do
      begin
        var when := cr.d.earned[b.id];
        var pg := b.prog(t, cr.d);
        var c := pg[0]; var g := pg[1];
        var foot := '';
        if Truthy(when) then foot := '<small class="cr-when">erreicht am ' + dateOf(when) + '</small>'
        else if g > 1 then foot := '<div class="cr-bar thin"><i style="width:' + JStr(MathRound(Min(c / g, 1) * 100)) + '%"></i></div>';
        var on := '';
        if Truthy(when) then on := 'on';
        result := result + '<div class="cr-badge ' + on + '"><i>' + MEDAL + '</i><b>' + esc(b.title) + '</b><small>' + esc(b.desc) + '</small>' + foot + '</div>';
      end;
      result := result + '</div>';
    end;

  var logbook := function: String
    begin
      var list := cr.logbook;
      if ArrLen(list) = 0 then exit('<h3>Flugbuch</h3><p class="sw-empty">Noch keine Flüge. Starte einen Flug, er wird hier automatisch eingetragen.</p>');
      var rt := RESULT_TEXT; var gt := GRADE_TEXT;
      var rowsH := '';
      for var i := 0 to ArrLen(list) - 1 do
      begin
        var f := list[i];
        var res := '<span class="cr-res ' + esc(f.result) + '">' + esc(OrElse(rt[f.result], f.result)) + '</span>';
        var ldg: String;
        if IsNullish(f.bestFpm) then ldg := '–' else ldg := num(f.bestFpm) + ' <small class="cr-g ' + esc(f.grade) + '">' + esc(OrElse(gt[f.grade], '')) + '</small>';
        var ms := '';
        if Truthy(f.mission) then ms := '<small>' + esc(f.mission) + '</small>';
        rowsH := rowsH + '<tr><td>' + dateOf(f.date) + ' <small>' + clockOf(f.date) + '</small></td><td>' + esc(f.aircraftName) + ms + '</td><td>' + esc(OrElse(f.from, '–')) + '</td><td>' + esc(OrElse(f.&to, '–'))
          + '</td><td>' + hhmmDur(f.airS) + '</td><td>' + num(f.landings) + '</td><td>' + ldg + '</td><td>' + num(f.maxAltFt) + '</td><td>' + res + '</td></tr>';
      end;
      result := '<h3>Flugbuch <span class="cr-count">' + IntToStr(ArrLen(list)) + ' Flüge</span></h3><div class="cr-logwrap"><table class="cr-log">'#10
        + '      <thead><tr><th>Datum</th><th>Flugzeug</th><th>Von</th><th>Nach</th><th>Dauer</th><th>Ldg.</th><th>Beste (fpm)</th><th>Max. ft</th><th>Ergebnis</th></tr></thead>'#10
        + '      <tbody>' + rowsH + '</tbody></table></div>';
    end;

  // the chip and the home card
  summary := procedure
    begin
      var L := cr.licence;
      var sub := CallFn(dollar, 'career-sub');
      if Truthy(sub) then sub.textContent := L.lic.title + ' · ' + hours(cr.totals.airS) + ' h';
      var chip := CallFn(dollar, 'pilot-lic');
      if Truthy(chip) then chip.textContent := L.lic.short;
    end;

  refresh := procedure
    begin
      summary();
      body.innerHTML := header() + tiles() + licences() + aircraft() + badges() + logbook();
    end;

  // export: a JSON download
  CallFn(dollar, 'cr-export').onclick := procedure
    begin
      var js := cr.exportJson(JStr(CallFn(pilot)));
      var a := JDoc.createElement('a');
      asm
        const blob = new Blob([@js], { type: 'application/json' });
        (@a).href = URL.createObjectURL(blob);
        (@a).download = 'skyworld-karriere-' + new Date().toISOString().slice(0, 10) + '.json';
      end;
      JDoc.body.append(a);
      a.click();
      a.remove();
      JWin.setTimeout(procedure begin asm URL.revokeObjectURL((@a).href); end; end, 1000);
      say('Karriere exportiert.', false);
    end;
  // import: replaces everything
  fileEl := CallFn(dollar, 'cr-file');
  CallFn(dollar, 'cr-import').onclick := procedure begin fileEl.click(); end;
  fileEl.onchange := function: Variant
    begin
      result := JPromiseCtor.resolve();
      var f: Variant;
      asm @f = (@fileEl).files?.[0]; end;
      fileEl.value := '';
      if not Truthy(f) then exit;
      var ok := procedure (text: Variant)
        begin
          try
            var name := cr.importJson(JStr(text));
            if name <> '' then CallFn(setPilot, name);
            refresh();
            say('Karriere importiert: ' + IntToStr(ArrLen(cr.flights)) + ' Flüge.', false);
          except
            on e: Exception do say('Import fehlgeschlagen: ' + ErrText(e), true);
          end;
        end;
      var fail := procedure (e: Variant) begin say('Import fehlgeschlagen: ' + JStr(e.message), true); end;
      var okv, failv: Variant;
      asm @okv = @ok; @failv = @fail; end;
      result := f.text().then(okv, failv);
    end;
  // reset: asks in the pane first
  CallFn(dollar, 'cr-reset').onclick := procedure
    begin
      confirm.hidden := false;
      say('', false);
    end;
  CallFn(dollar, 'cr-reset-no').onclick := procedure begin confirm.hidden := true; end;
  CallFn(dollar, 'cr-reset-yes').onclick := procedure
    begin
      cr.reset;
      confirm.hidden := true;
      refresh();
      say('Karriere zurückgesetzt.', false);
    end;
  // fresh whenever the pane is opened (the chip or the card)
  var menu := JDoc.getElementById('menu');
  if Truthy(menu) then
    menu.addEventListener('click', procedure (e: Variant)
      begin
        if Truthy(e.target.closest('[data-go="career"]')) then
        begin
          confirm.hidden := true;
          say('', false);
          refresh();
        end;
      end);

  refresh();
  result := O(['refresh', boxProc(refresh), 'summary', boxProc(summary)]);
end;

end.
