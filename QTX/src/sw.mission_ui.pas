unit sw.mission_ui;

// 1:1 port of NativeJS/src/mission_ui.js
// The missions pane (list, route map, details) and the mission editor
// (click start, waypoints and goal on a world map). The logic is sw.mission;
// main hands in what it needs through `ctx` (a JS object):
// { $, airports(): [], findAirport(ident), runwayStarts(apt), presets: [[id, name], …],
//   startMission(m), startLesson(l), go(pane), fill(range), lessons, lessonsDone() }
// Missions, drafts and lessons are JS objects.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.worldmap, sw.mission;

// returns { ready(apts), refresh() } (a JS object)
function setupMissions(ctx: Variant): Variant;

implementation

function esc(v: Variant): String;
begin
  result := StrReplace(StrReplace(StrReplace(StrReplace(StrReplace(JStr(v), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;'), '''', '&#39;');
end;

// JS hhmm of mission_ui (not sw.ui's)
function mHhmm(h: Float): String;
begin
  result := PadStart(JStr(FMod(MathFloor(h), 24)), 2, '0') + ':' + PadStart(JStr(FMod(MathRound(FMod(h, 1) * 60), 60)), 2, '0');
end;

function fmtLL(lat, lon: Float): String;
begin
  var ns := 'S'; var ew := 'W';
  if lat >= 0 then ns := 'N';
  if lon >= 0 then ew := 'O';
  result := Fixed(Abs(lat), 3) + '° ' + ns + ', ' + Fixed(Abs(lon), 3) + '° ' + ew;
end;

function rep(const s: String; n: Integer): String;
begin
  result := '';
  for var i := 1 to n do result := result + s;
end;

function stars(n: Integer): String;
begin
  result := rep('★', n) + rep('☆', 3 - n);
end;

function localeDe(v: Variant): String;
begin
  asm @result = (@v).toLocaleString('de-DE'); end;
end;

function clone(v: Variant): Variant;
begin
  result := JsonParse(JsonStringify(v));
end;

function spread(v, extra: Variant): Variant;
begin
  result := ObjAssign(ObjAssign(NewObj, v), extra);
end;

type
  TShowFn = procedure (m: Variant);
  TToolFn = procedure (const t: String);
  TPlainFn = procedure;
  TRouteFn = procedure (fit: Boolean);

// (one function per button: closures made in a loop would share their variables)
function clickOf(fn: TShowFn; v: Variant): Variant;
begin
  var p := procedure begin fn(v); end;
  asm @result = @p; end;
end;

function toolClick(fn: TToolFn; const t: String): Variant;
begin
  var p := procedure begin fn(t); end;
  asm @result = @p; end;
end;

// one waypoint's row in the editor
function wpRow(draft, w: Variant; i: Integer; sync: TPlainFn; drawRoute: TRouteFn): Variant;
begin
  var li := JDoc.createElement('li');
  li.innerHTML := '<i>' + IntToStr(i + 1) + '</i><input value="' + esc(w.name) + '" maxlength="24" title="Name" /><input type="number" min="100" max="10000" step="100" value="' + JStr(w.radius_m) + '" title="Radius in Metern" /><button type="button" title="Entfernen">×</button>';
  var ins := li.querySelectorAll('input');
  var name := ins[0]; var r := ins[1];
  name.oninput := procedure
    begin
      w.name := name.value;
      drawRoute(false);
    end;
  r.oninput := procedure
    begin
      w.radius_m := JNum(r.value);
      drawRoute(false);
    end;
  li.querySelector('button').onclick := procedure
    begin
      draft.waypoints.splice(i, 1);
      sync();
    end;
  result := li;
end;

function setupMissions(ctx: Variant): Variant;
var
  dollar, list, detail, draft, current, wxSel: Variant;
  map, emap: TWorldMap;
  tool: String;
  wxName: function (id: Variant): String;
  placeName: function (ident: Variant): String;
  startText: function (s: Variant): String;
  goalText: function (g: Variant): String;
  all: function: Variant;
  render: procedure;
  show: TShowFn;
  showLesson: TShowFn;
  download: TShowFn;
  edit: TShowFn;
  setTool: TToolFn;
  place: TShowFn;
  sync: TPlainFn;
  drawRoute: TRouteFn;
  collect: function: Variant;
  showTod: procedure;
  q: function (const id: String): Variant;
begin
  dollar := ctx['$'];
  q := lambda (const id: String): Variant => CallFn(dollar, id);
  wxName := function (id: Variant): String
    begin
      if JStr(id) = 'live' then exit('Echtes Wetter');
      var ps := ctx.presets;
      for var i := 0 to ArrLen(ps) - 1 do
        if SameValue(ps[i][0], id) then
        begin
          result := JStr(OrElse(ps[i][1], id));
          exit;
        end;
      result := JStr(id);
    end;
  placeName := function (ident: Variant): String
    begin
      var a := ctx.findAirport(ident);
      if Truthy(a) then result := JStr(a.ident) + ' ' + JStr(OrElse(a.city, a.name)) else result := JStr(ident);
    end;
  startText := function (s: Variant): String
    begin
      if JStr(s.&type) = 'air' then
        result := 'Luftstart ' + localeDe(s.alt_ft) + ' ft, Kurs ' + PadStart(JStr(s.heading), 3, '0') + '°'
      else
      begin
        var kind := 'Bahn';
        if JStr(s.&type) = 'approach' then kind := 'Anflug';
        result := placeName(s.airport) + ' · ' + kind + ' ' + JStr(OrElse(s.runway, '?'));
      end;
    end;
  goalText := function (g: Variant): String
    begin
      if JStr(g.&type) = 'land' then result := 'Landen in ' + placeName(g.airport) else result := 'Erreiche ' + JStr(g.name);
    end;

  // ---------------------------------------------------------------- the list
  list := q('m-list'); detail := q('m-detail');
  map := TWorldMap.Create(q('m-map'), NewObj);
  current := JNull;
  all := function: Variant
    begin
      result := BUILTIN.concat(customMissions);
    end;

  render := procedure
    begin
      list.innerHTML := '';
      var own := customMissions;
      var group := procedure (const title: String; ms: Variant)
        begin
          if ArrLen(ms) = 0 then exit;
          var h := JDoc.createElement('h3');
          h.textContent := title;
          list.append(h);
          var diff := DIFFICULTY;
          for var i := 0 to ArrLen(ms) - 1 do
          begin
            var m := ms[i];
            var b := JDoc.createElement('button');
            b.&type := 'button';
            var onc := '';
            if Truthy(current) and SameValue(current.id, m.id) then onc := ' on';
            b.className := 'sw-mitem' + onc;
            b.dataset.id := m.id;
            var best := bestOf(JStr(m.id));
            var d := Integer(m.difficulty);
            var bs: String;
            if Truthy(best) then bs := stars(Integer(best.stars)) + ' ' + JStr(best.score) else bs := 'noch nicht geflogen';
            b.innerHTML := '<b>' + esc(m.title) + '</b><span><span class="diff" title="' + diff[d] + '">' + rep('●', d) + rep('○', 3 - d) + '</span><span>' + bs + '</span></span>';
            b.onclick := clickOf(show, m);
            list.append(b);
          end;
        end;
      // the flight school's lessons first
      if Truthy(ctx.lessons) and (ArrLen(ctx.lessons) > 0) then
      begin
        var h := JDoc.createElement('h3');
        h.textContent := 'Flugschule';
        list.append(h);
        var done := ctx.lessonsDone();
        var ls := ctx.lessons;
        for var i := 0 to ArrLen(ls) - 1 do
        begin
          var l := ls[i];
          var b := JDoc.createElement('button');
          b.&type := 'button';
          var onc := '';
          if Truthy(current) and SameValue(current.id, l.id) then onc := ' on';
          b.className := 'sw-mitem lesson' + onc;
          b.dataset.id := l.id;
          var st: String;
          if Truthy(done[l.id]) then st := '✓ abgeschlossen' else st := 'offen';
          b.innerHTML := '<b>' + esc(l.title) + '</b><span><span>' + IntToStr(ArrLen(l.steps)) + ' Schritte · ' + JStr(l.minutes) + ' min</span><span>' + st + '</span></span>';
          b.onclick := clickOf(showLesson, l);
          list.append(b);
        end;
      end;
      group('Mitgeliefert', BUILTIN);
      group('Eigene', own);
      var sub := q('card-missions-sub');
      if Truthy(sub) then sub.textContent := IntToStr(ArrLen(BUILTIN) + ArrLen(own)) + ' Missionen, eigener Editor';
    end;

  show := procedure (m: Variant)
    begin
      current := m;
      var bs := list.querySelectorAll('.sw-mitem');
      for var i := 0 to ArrLen(bs) - 1 do bs[i].classList.toggle('on', SameValue(bs[i].dataset.id, m.id));
      var pts := routePoints(m, ctx.findAirport);
      map.setRoute(pts);
      var own := not JStr(m.id).StartsWith('b-');
      var best := bestOf(JStr(m.id));
      var nm := routeLength(pts) / 1852;
      var diff := DIFFICULTY;
      var lim := '';
      if Truthy(m.limits.time_min) then lim := '<span>Zeitlimit <b>' + JStr(m.limits.time_min) + ' min</b></span>';
      var bst := '';
      if Truthy(best) then bst := '<span>Bestleistung <b>' + stars(Integer(best.stars)) + ' ' + JStr(best.score) + ' Punkte, ' + clock(JNum(best.time)) + '</b></span>';
      var editT := 'Als Kopie bearbeiten';
      if own then editT := 'Bearbeiten';
      var delB := '';
      if own then delB := '<button type="button" class="sw-btn ghost" data-act="delete">Löschen</button>';
      detail.innerHTML := #10'      <h4>' + esc(m.title) + '</h4>'#10
        + '      <p>' + esc(OrElse(m.desc, 'Keine Beschreibung.')) + '</p>'#10
        + '      <div class="sw-facts">'#10
        + '        <span>Start <b>' + esc(startText(m.start)) + '</b></span>'#10
        + '        <span>Ziel <b>' + esc(goalText(m.goal)) + '</b></span>'#10
        + '        <span>Strecke <b>' + Fixed(nm, 0) + ' NM</b></span>'#10
        + '        <span>Wegpunkte <b>' + IntToStr(ArrLen(m.waypoints)) + '</b></span>'#10
        + '        <span>Zeit <b>' + mHhmm(JNum(m.tod)) + '</b></span>'#10
        + '        <span>Wetter <b>' + esc(wxName(m.weather)) + '</b></span>'#10
        + '        ' + lim + #10
        + '        <span>Schwierigkeit <b>' + diff[Integer(m.difficulty)] + '</b></span>'#10
        + '        ' + bst + #10
        + '      </div>'#10
        + '      <div class="sw-mbtns">'#10
        + '        <button type="button" class="sw-btn go" data-act="fly">Mission starten</button>'#10
        + '        <button type="button" class="sw-btn ghost" data-act="edit">' + editT + '</button>'#10
        + '        <button type="button" class="sw-btn ghost" data-act="export">Exportieren</button>'#10
        + '        ' + delB + #10
        + '      </div>';
      detail.querySelector('[data-act=fly]').onclick := procedure begin ctx.startMission(m); end;
      detail.querySelector('[data-act=edit]').onclick := procedure
        begin
          if own then edit(m) else edit(spread(m, O(['id', '', 'title', JStr(m.title) + ' (Kopie)'])));
        end;
      detail.querySelector('[data-act=export]').onclick := procedure begin download(m); end;
      var del := detail.querySelector('[data-act=delete]');
      if Truthy(del) then
      begin
        var armed := false;
        del.onclick := procedure
          begin
            // a second click confirms (no browser dialog: it would stop the page)
            if not armed then
            begin
              armed := true;
              del.textContent := 'Wirklich löschen?';
              del.classList.add('danger');
              exit;
            end;
            deleteMission(JStr(m.id));
            current := JNull;
            render();
            show(BUILTIN[0]);
          end;
      end;
    end;

  showLesson := procedure (l: Variant)
    begin
      current := l;
      var bs := list.querySelectorAll('.sw-mitem');
      for var i := 0 to ArrLen(bs) - 1 do bs[i].classList.toggle('on', SameValue(bs[i].dataset.id, l.id));
      var s := l.scenario.start;
      var a: Variant := JNull;
      if JStr(s.&type) <> 'air' then a := ctx.findAirport(s.airport);
      if Truthy(a) then
      begin
        map.setRoute(Arr([O(['lat', a.lat, 'lon', a.lon, 'kind', 'start', 'name', a.ident])]), false);
        map.flyTo(JNum(a.lat), JNum(a.lon), 11);
      end
      else
      begin
        map.setRoute(Arr([O(['lat', s.lat, 'lon', s.lon, 'kind', 'start', 'name', 'Start'])]), false);
        map.flyTo(JNum(s.lat), JNum(s.lon), 11);
      end;
      var done := ctx.lessonsDone()[l.id];
      var stH: String;
      if JStr(s.&type) = 'air' then stH := startText(spread(s, NewObj)) else stH := startText(spread(s, O(['runway', s.runway])));
      var steps := '';
      for var i := 0 to ArrLen(l.steps) - 2 do
      begin
        var t := l.steps[i].text;
        var tx: String;
        asm @tx = String(@t).replace(/\{\w+\}°?/g, '…'); end;
        steps := steps + '<li>' + esc(tx) + '</li>';
      end;
      var stand := 'offen';
      if Truthy(done) then stand := 'abgeschlossen';
      detail.innerHTML := #10'      <h4>' + esc(l.title) + '</h4>'#10
        + '      <p>' + esc(l.desc) + '</p>'#10
        + '      <div class="sw-facts">'#10
        + '        <span>Start <b>' + esc(stH) + '</b></span>'#10
        + '        <span>Schritte <b>' + IntToStr(ArrLen(l.steps)) + '</b></span>'#10
        + '        <span>Dauer <b>etwa ' + JStr(l.minutes) + ' min</b></span>'#10
        + '        <span>Stand <b>' + stand + '</b></span>'#10
        + '      </div>'#10
        + '      <ol class="sw-lsteps">' + steps + '</ol>'#10
        + '      <div class="sw-mbtns"><button type="button" class="sw-btn go" data-act="fly">Lektion starten</button></div>';
      detail.querySelector('[data-act=fly]').onclick := procedure begin ctx.startLesson(l); end;
    end;

  download := procedure (m: Variant)
    begin
      var js := JsonStringify(m, JNull, 2);
      var a := JDoc.createElement('a');
      var title := JStr(OrElse(m.title, 'mission'));
      asm
        const blob = new Blob([@js], { type: 'application/json' });
        (@a).href = URL.createObjectURL(blob);
        (@a).download = (@title).replace(/[^\wäöüÄÖÜß-]+/g, '_').slice(0, 40) + '.json';
      end;
      a.click();
      JWin.setTimeout(procedure begin asm URL.revokeObjectURL((@a).href); end; end, 1000);
    end;

  // import one mission, or an array of them, from a JSON file
  q('m-import').onclick := procedure begin q('m-file').click(); end;
  q('m-file').onchange := function (e: Variant): Variant
    begin
      result := JPromiseCtor.resolve();
      var f: Variant;
      asm @f = (@e).target.files?.[0]; end;
      e.target.value := '';
      if not Truthy(f) then exit;
      var ok := procedure (text: Variant)
        begin
          try
            var data := JsonParse(JStr(text));
            var last: Variant := JNull;
            var items := data;
            if not IsArrayJS(data) then items := Arr([data]);
            for var i := 0 to ArrLen(items) - 1 do last := saveMission(spread(normalizeMission(items[i]), O(['id', ''])));
            render();
            if Truthy(last) then show(last);
          except
            on err: Exception do detail.innerHTML := '<p class="err">Import fehlgeschlagen: ' + esc(ErrText(err)) + '</p>';
          end;
        end;
      var fail := procedure (err: Variant) begin detail.innerHTML := '<p class="err">Import fehlgeschlagen: ' + esc(err.message) + '</p>'; end;
      var okv, failv: Variant;
      asm @okv = @ok; @failv = @fail; end;
      result := f.text().then(okv, failv);
    end;
  q('m-new').onclick := procedure begin edit(JNull); end;

  // ---------------------------------------------------------------- the editor
  var onA := procedure (a: Variant) begin place(O(['airport', a])); end;
  var onP := procedure (lat, lon: Float) begin place(O(['lat', lat, 'lon', lon])); end;
  var onAv, onPv: Variant;
  asm @onAv = @onA; @onPv = @onP; end;
  emap := TWorldMap.Create(q('e-map'), O(['onAirport', onAv, 'onPoint', onPv]));
  draft := JNull;
  tool := 'start';
  var HINT := O([
    'start', 'Start setzen: Flughafen anklicken (Startbahn) oder freien Punkt (Luftstart)',
    'wp', 'Wegpunkt hinzufügen: in die Karte klicken (auch auf einen Flughafen)',
    'goal', 'Ziel setzen: Flughafen anklicken (Landung) oder freien Punkt (Gebiet erreichen)']);
  setTool := procedure (const t: String)
    begin
      tool := t;
      var bs := JDoc.querySelectorAll('.sw-tools [data-tool]');
      for var i := 0 to ArrLen(bs) - 1 do bs[i].classList.toggle('on', JStr(bs[i].dataset.tool) = t);
      q('e-hint').textContent := HINT[t];
    end;
  var tbs := JDoc.querySelectorAll('.sw-tools [data-tool]');
  for var i := 0 to ArrLen(tbs) - 1 do tbs[i].onclick := toolClick(setTool, JStr(tbs[i].dataset.tool));

  wxSel := q('e-wx');
  var ps := ctx.presets;
  for var i := 0 to ArrLen(ps) - 1 do
  begin
    var nmv := ps[i][1]; var idv := ps[i][0];
    asm (@wxSel).append(new Option(@nmv, @idv)); end;
  end;
  asm (@wxSel).append(new Option('Echtes Wetter (METAR, Open-Meteo)', 'live')); end;

  // a map click with the current tool
  place := procedure (p: Variant)
    begin
      var airport := p.airport; var lat := p.lat; var lon := p.lon;
      emap.sel := JNull;
      emap.point := JNull;
      if tool = 'start' then
      begin
        if Truthy(airport) then
        begin
          var st := ctx.runwayStarts(airport);
          var ty := 'runway';
          if Truthy(draft.start) and (JStr(draft.start.&type) = 'approach') then ty := 'approach';
          var rn: Variant := '';
          if ArrLen(st) > 0 then rn := OrElse(st[0].name, '');
          draft.start := O(['type', ty, 'airport', airport.ident, 'runway', rn, 'cold', false]);
        end
        else
        begin
          var alt: Variant := 3000; var hdg: Variant := 0;
          if Truthy(draft.start) then
          begin
            alt := OrElse(draft.start.alt_ft, 3000);
            hdg := OrElse(draft.start.heading, 0);
          end;
          draft.start := O(['type', 'air', 'lat', lat, 'lon', lon, 'alt_ft', alt, 'heading', hdg]);
        end;
        if Truthy(draft.goal) then setTool('wp') else setTool('goal');
      end
      else if tool = 'wp' then
      begin
        var pt: Variant;
        if Truthy(airport) then pt := O(['lat', airport.lat, 'lon', airport.lon, 'name', airport.ident])
        else pt := O(['lat', lat, 'lon', lon, 'name', 'WP' + IntToStr(ArrLen(draft.waypoints) + 1)]);
        draft.waypoints.push(spread(pt, O(['radius_m', 1000])));
      end
      else
      begin
        if Truthy(airport) then draft.goal := O(['type', 'land', 'airport', airport.ident])
        else draft.goal := O(['type', 'reach', 'lat', lat, 'lon', lon, 'radius_m', 1000, 'name', 'Ziel']);
        setTool('wp');
      end;
      sync();
    end;

  // the side column and the route from the draft
  sync := procedure
    begin
      q('e-err').textContent := '';
      // start
      var sb := q('e-start');
      var s := draft.start;
      if not Truthy(s) then sb.innerHTML := '<p class="sw-empty">Noch nicht gesetzt: Werkzeug „Start“, dann in die Karte klicken.</p>'
      else if JStr(s.&type) = 'air' then
      begin
        sb.innerHTML := '<div class="sw-esum">Luftstart<small>' + fmtLL(JNum(s.lat), JNum(s.lon)) + '</small></div>'#10
          + '        <div class="sw-grid2"><label>Höhe über Grund (ft) <input type="number" id="e-alt" min="300" max="30000" step="100" value="' + JStr(s.alt_ft) + '" /></label>'#10
          + '        <label>Kurs (°) <input type="number" id="e-hdg" min="0" max="359" step="1" value="' + JStr(s.heading) + '" /></label></div>';
        q('e-alt').oninput := procedure (e: Variant) begin s.alt_ft := JNum(e.target.value); drawRoute(false); end;
        q('e-hdg').oninput := procedure (e: Variant) begin s.heading := JNum(e.target.value); drawRoute(false); end;
      end
      else
      begin
        var a := ctx.findAirport(s.airport);
        var st: Variant := NewArr;
        if Truthy(a) then st := ctx.runwayStarts(a);
        var head, small: String;
        if Truthy(a) then head := esc(JStr(a.ident) + ' · ' + JStr(a.name)) else head := esc(s.airport);
        if Truthy(a) then small := esc(JStr(OrElse(a.city, '')) + ' ' + JStr(a.country)) else small := 'Flughafen nicht gefunden';
        var opts := '';
        for var i := 0 to ArrLen(st) - 1 do
        begin
          var sel := '';
          if sameRunway(st[i].name, s.runway) then sel := 'selected';
          opts := opts + '<option ' + sel + '>' + esc(st[i].name) + '</option>';
        end;
        if opts = '' then opts := '<option value="">Mitte</option>';
        var appr := ''; var cold := ''; var dis := '';
        if JStr(s.&type) = 'approach' then
        begin
          appr := 'selected';
          dis := 'disabled';
        end;
        if Truthy(s.cold) then cold := 'checked';
        sb.innerHTML := '<div class="sw-esum">' + head + '<small>' + small + '</small></div>'#10
          + '        <div class="sw-grid2"><label>Startbahn <select id="e-rwy">' + opts + '</select></label>'#10
          + '        <label>Startart <select id="e-stype"><option value="runway">Auf der Bahn</option><option value="approach" ' + appr + '>Im Anflug</option></select></label></div>'#10
          + '        <label class="row"><input type="checkbox" id="e-cold" ' + cold + ' ' + dis + ' /> Kalt und dunkel</label>';
        q('e-rwy').onchange := procedure (e: Variant) begin s.runway := e.target.value; end;
        q('e-stype').onchange := procedure (e: Variant)
          begin
            s.&type := e.target.value;
            if JStr(s.&type) = 'approach' then s.cold := false;
            sync();
          end;
        q('e-cold').onchange := procedure (e: Variant) begin s.cold := e.target.checked; end;
      end;
      // waypoints
      var wl := q('e-wps');
      if ArrLen(draft.waypoints) > 0 then wl.innerHTML := '' else wl.innerHTML := '<li class="sw-empty">Keine. Werkzeug „Wegpunkt“, dann in die Karte klicken.</li>';
      for var i := 0 to ArrLen(draft.waypoints) - 1 do wl.append(wpRow(draft, draft.waypoints[i], i, sync, drawRoute));
      // goal
      var gb := q('e-goal');
      var g := draft.goal;
      if not Truthy(g) then gb.innerHTML := '<p class="sw-empty">Noch nicht gesetzt: Werkzeug „Ziel“, dann in die Karte klicken.</p>'
      else if JStr(g.&type) = 'land' then
      begin
        var a := ctx.findAirport(g.airport);
        var nm: String;
        if Truthy(a) then nm := esc(JStr(a.ident) + ' · ' + JStr(a.name)) else nm := esc(g.airport);
        gb.innerHTML := '<div class="sw-esum">Landen in ' + nm + '<small>Aufsetzen und ausrollen; bewertet werden Sinkrate und Mittellinie</small></div>';
      end
      else
      begin
        gb.innerHTML := '<div class="sw-esum">Gebiet erreichen<small>' + fmtLL(JNum(g.lat), JNum(g.lon)) + '</small></div>'#10
          + '        <div class="sw-grid2"><label>Name <input id="e-gname" maxlength="24" value="' + esc(g.name) + '" /></label>'#10
          + '        <label>Radius (m) <input type="number" id="e-grad" min="100" max="20000" step="100" value="' + JStr(g.radius_m) + '" /></label></div>';
        q('e-gname').oninput := procedure (e: Variant) begin g.name := e.target.value; drawRoute(false); end;
        q('e-grad').oninput := procedure (e: Variant) begin g.radius_m := JNum(e.target.value); drawRoute(false); end;
      end;
      drawRoute(false);
    end;

  drawRoute := procedure (fit: Boolean)
    begin
      if (not Truthy(draft.start)) and (not Truthy(draft.goal)) then
      begin
        emap.setRoute(JNull);
        exit;
      end;
      var m := O(['start', OrElse(draft.start, O(['type', 'air', 'lat', 0, 'lon', 0])), 'waypoints', draft.waypoints, 'goal', OrElse(draft.goal, O(['type', 'reach', 'lat', 0, 'lon', 0]))]);
      var pts := routePoints(m, ctx.findAirport);
      if not Truthy(draft.start) then pts := pts.filter(lambda (p: Variant): Boolean => JStr(p.kind) <> 'start');
      if not Truthy(draft.goal) then pts := pts.filter(lambda (p: Variant): Boolean => JStr(p.kind) <> 'goal');
      emap.setRoute(pts, fit and (ArrLen(pts) > 1));
    end;

  // the editor's fields into a checked mission (throws with a message)
  collect := function: Variant
    begin
      if not Truthy(draft.start) then raise Exception.Create('Bitte einen Start setzen.');
      if not Truthy(draft.goal) then raise Exception.Create('Bitte ein Ziel setzen.');
      result := normalizeMission(spread(draft, O([
        'title', q('e-title').value,
        'desc', q('e-desc').value,
        'difficulty', JNum(q('e-diff').value),
        'weather', wxSel.value,
        'tod', JNum(q('e-tod').value),
        'limits', spread(draft.limits, O(['time_min', JNum(q('e-time').value), 'max_vs_fpm', JNum(q('e-vs').value)]))])));
    end;

  showTod := procedure
    begin
      q('e-tod-v').textContent := mHhmm(JNum(q('e-tod').value));
      if Truthy(ctx.fill) then ctx.fill(q('e-tod'));
    end;
  var showTodV: Variant;
  asm @showTodV = @showTod; end;
  q('e-tod').oninput := showTodV;

  edit := procedure (m: Variant)
    begin
      if Truthy(m) then draft := spread(clone(m), NewObj)
      else draft := O(['id', '', 'title', '', 'desc', '', 'difficulty', 1, 'start', JNull, 'waypoints', NewArr, 'goal', JNull, 'tod', 11, 'weather', 'fair',
        'limits', O(['time_min', 0, 'max_vs_fpm', 700, 'min_air_s', 20])]);
      q('e-title').value := draft.title;
      q('e-desc').value := OrElse(draft.desc, '');
      q('e-diff').value := JStr(OrElse(draft.difficulty, 1));
      wxSel.value := OrElse(draft.weather, 'fair');
      q('e-tod').value := Coalesce(draft.tod, 11);
      var lim := draft.limits;
      if Truthy(lim) then
      begin
        q('e-time').value := Coalesce(lim.time_min, 0);
        q('e-vs').value := Coalesce(lim.max_vs_fpm, 700);
      end
      else
      begin
        q('e-time').value := 0;
        q('e-vs').value := 700;
      end;
      showTod();
      if Truthy(draft.start) then
      begin
        if Truthy(draft.goal) then setTool('wp') else setTool('goal');
      end
      else setTool('start');
      ctx.go('medit');
      sync();
      drawRoute(true);
      if (not Truthy(draft.start)) and (not Truthy(draft.goal)) then emap.flyTo(47, 10, 4, 1);
    end;

  q('e-save').onclick := procedure
    begin
      try
        var m := saveMission(collect());
        draft.id := m.id;
        render();
        ctx.go('missions');
        show(m);
      except
        on e: Exception do q('e-err').textContent := ErrText(e);
      end;
    end;
  q('e-test').onclick := procedure
    begin
      try
        ctx.startMission(collect());
      except
        on e: Exception do q('e-err').textContent := ErrText(e);
      end;
    end;
  q('e-export').onclick := procedure
    begin
      try
        download(collect());
      except
        on e: Exception do q('e-err').textContent := ErrText(e);
      end;
    end;
  // typing in the editor must not fly the aircraft
  for var id in ['m-detail', 'e-title', 'e-desc'] do q(id).addEventListener('keydown', procedure (e: Variant) begin e.stopPropagation(); end);
  JDoc.querySelector('.sw-eside').addEventListener('keydown', procedure (e: Variant) begin e.stopPropagation(); end);

  var ready := procedure (apts: Variant)
    begin
      map.setAirports(apts);
      emap.setAirports(apts);
      render();
      if Truthy(ctx.lessons) and (ArrLen(ctx.lessons) > 0) and not Truthy(current) then showLesson(ctx.lessons[0])
      else show(OrElse(current, BUILTIN[0]));
    end;
  var refresh := procedure
    begin
      render();
      if Truthy(current) and Truthy(current.steps) then showLesson(current)
      else if Truthy(current) then
      begin
        var found: Variant := BUILTIN[0];
        var al := all();
        for var i := 0 to ArrLen(al) - 1 do if SameValue(al[i].id, current.id) then begin found := al[i]; break; end;
        show(found);
      end;
    end;
  var rv, fv: Variant;
  asm @rv = @ready; @fv = @refresh; end;
  result := O(['ready', rv, 'refresh', fv]);
end;

end.
