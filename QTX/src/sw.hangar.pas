unit sw.hangar;

// 1:1 port of NativeJS/src/hangar.js
// The hangar (hangar_ui.rs): every aircraft with its picture, figures and
// paint schemes, the one to fly picked out; and the FlightGear import from
// the player's own disk (sw.fg.store). The Cessna, the Robin, the Hornet and
// the 747 of the Rust original; the other Rust types are not wanted
// in the browser. Imported FlightGear aircraft show what they would fly as.
// AIRCRAFT (data) stays the JS literal; the imported aircraft are JS objects.

interface

uses
  qtx.sysutils, sw.js, sw.fg.store;

// the Rust original's aircraft (aircraft/*/mod.rs), figures from their Spec
function AIRCRAFT: Variant;

// ctx: { $, go(pane), liveries(aircraft): [{id, name, main, trim}], livery(aircraft): id,
//        setLivery(aircraft, id), cssColour, chosen(): aircraft id, choose(id) } (JS functions)
// Returns { refresh(), show() }.
function setupHangar(ctx: Variant): Variant;

implementation

var gAircraft, gRefitted: Variant;

function AIRCRAFT: Variant;
begin
  if not Truthy(gAircraft) then
  asm
    const KT = 0.514444;
    @gAircraft = [
      { id: 'c172', name: 'Cessna 172RG', img: 'c172', fly: true, blurb: 'Viersitzer mit 180 PS und Einziehfahrwerk. Gutmütig und langsam: 125 kt Höchstgeschwindigkeit.', facts: { span: 11.0, area: 16.2, mass: 1100, vne: 83.9 / KT, cruise: 55 / KT, engines: '1 × Kolben, 180 PS' } },
      { id: 'dr400', name: 'Robin DR 400/180', img: 'dr400', fly: true, blurb: 'Französischer Holz-Viersitzer und Schleppflugzeug, 180 PS, festes Fahrwerk. Leicht an den Rudern, 60° Klappen für steile, kurze Landungen.', facts: { span: 8.72, area: 13.6, mass: 900, vne: 85.6 / KT, cruise: 62 / KT, engines: '1 × Kolben, 180 PS' } },
      { id: 'fa18', name: 'F/A-18C Hornet', img: 'fa18', fly: true, blurb: 'Zweistrahliger Trägerjäger, 15,5 t. Fly-by-Wire begrenzt auf 7,5 g; Leertaste Nachbrenner, / Bremsklappe. Anflug mit 135 kt.', facts: { span: 11.43, area: 37.16, mass: 15500, vne: 750, cruise: 180 / KT, engines: '2 × Turbofan mit Nachbrenner' } },
      { id: 'b747', name: 'Boeing 747-400', img: '747', fly: true, blurb: 'Vierstrahliges Großraumflugzeug, 290 t. Schwer und träge an den Rudern; Reise mit Mach 0,85, Anflug mit 150 kt.', facts: { span: 64.4, area: 541.2, mass: 290000, vne: 365, cruise: 'Mach 0,85', engines: '4 × Turbofan' } },
      { id: 'heli', name: 'LH-2 Leichthubschrauber', img: 'heli', fly: true, blurb: 'Fiktiver zweisitziger Kolben-Hubschrauber der R22-Klasse. Pitch (Kollektiv) mit den Gas-Tasten, Steuerknüppel als Zyklik, Pedale für den Heckrotor; Schweben bei etwa 60 % Pitch, Autorotation bei Motorausfall.', facts: { span: 7.67, area: 46.2, mass: 590, vne: 102, cruise: 80, engines: '1 × Kolben, 124 PS' } },
      { id: 'a350', name: 'Airbus A350-900', img: 'a350', fly: true, blurb: 'Zweistrahliges Langstrecken-Großraumflugzeug, 220 t. Fly-by-Wire mit Sidesticks; Reise mit Mach 0,85 in 35–43.000 ft, Vorflügel und Klappen 1/2/3/FULL, Anflug mit etwa 140 kt. Taste 6 (Kabinenhaube): Tür 1L.', facts: { span: 64.75, area: 442, mass: 220262, vne: 340, cruise: 'Mach 0,85', engines: '2 × Turbofan (Trent XWB-84)' } },
    ];
  end;
  result := gAircraft;
end;

function BASE_NAME: Variant;
begin
  result := O(['c172', 'Cessna 172', 'fa18', 'F/A-18C Hornet', 'b747', 'Boeing 747']);
end;

function ENGINE: Variant;
begin
  result := O(['piston', 'Kolben', 'turboprop', 'Turboprop', 'turbine', 'Jet', 'rocket', 'Rakete', 'electric', 'Elektro', 'unbekannt', '?']);
end;

function refitted: Variant;
begin
  if not Truthy(gRefitted) then gRefitted := NewSet;
  result := gRefitted;
end;

function esc(v: Variant): String;
begin
  var s := '';
  if not IsNullish(v) then s := JStr(v);
  result := StrReplace(StrReplace(StrReplace(StrReplace(StrReplace(s, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;'), '''', '&#39;');
end;

function fmt(x: Variant; d: Integer = 0): String;
begin
  asm @result = Number.isFinite(@x) ? (@x).toLocaleString('de-DE', { maximumFractionDigits: @d }) : '—'; end;
end;

function massText(kg: Variant): String;
begin
  if not IsFiniteJS(kg) then result := '—'
  else if JNum(kg) >= 10000 then result := fmt(JNum(kg) / 1000, 1) + ' t'
  else result := fmt(kg) + ' kg';
end;

function boxProc(p: procedure): Variant;
begin
  asm @result = @p; end;
end;

// facts(rows): rows = [[k, v | null]]
function facts(rows: Variant): String;
begin
  result := '<div class="sw-facts h-facts">';
  for var i := 0 to ArrLen(rows) - 1 do
  begin
    var r := rows[i];
    if IsNullish(r[1]) then continue;
    result := result + '<span>' + esc(r[0]) + ' <b>' + esc(r[1]) + '</b></span>';
  end;
  result := result + '</div>';
end;

function nullIf(ok: Boolean; const v: String): Variant;
begin
  if ok then result := v else result := JNull;
end;

type
  TTabsFn = procedure (const name: String);
  TShowFn = procedure (key: String);
  TRenderFn = procedure;

// (one function per button: closures made in a loop would share their variables)
function TabClick(tabs: TTabsFn; const nm: String): Variant;
begin
  var p := procedure begin tabs(nm); end;
  asm @result = @p; end;
end;

function ShowClick(show: TShowFn; const key: String): Variant;
begin
  var p := procedure begin show(key); end;
  asm @result = @p; end;
end;

// a paint scheme's button
function LiveryButton(ctx, a, l: Variant; const key: String; show: TShowFn; render: TRenderFn): Variant;
begin
  var b := JDoc.createElement('button');
  b.type := 'button';
  b.dataset.id := l.id;
  b.setAttribute('role', 'radio');
  b.title := l.name;
  if SameValue(l.id, ctx.livery(a.id)) then b.setAttribute('aria-checked', 'true') else b.setAttribute('aria-checked', 'false');
  var main, trim: String;
  if Truthy(l.main) then main := JStr(ctx.cssColour(l.main)) else main := 'linear-gradient(135deg, #c9cbce, #8d9094)';
  if Truthy(l.trim) then trim := JStr(ctx.cssColour(l.trim)) else trim := '#6a6d71';
  b.innerHTML := '<span class="sw" style="background:' + main + '"><i style="background:' + trim + '"></i></span><span>' + esc(l.name) + '</span>';
  b.onclick := procedure
    begin
      ctx.setLivery(a.id, l.id);
      show(key);
      render();
    end;
  result := b;
end;

// one thumbnail after the ones before (refresh)
function ThumbStep(chain, m, urls: Variant): Variant;
begin
  result := chain.then(function (x: Variant): Variant
    begin
      result := JNull;
      if Truthy(urls.has(m.folder)) or not Truthy(m.thumb) then exit;
      result := getFile(JStr(m.folder), JStr(m.thumb)).catch(lambda (e: Variant): Variant => JNull).then(procedure (b: Variant)
        begin
          if Truthy(b) then
          begin
            var u: Variant;
            asm @u = URL.createObjectURL(@b); end;
            urls.set(m.folder, u);
          end;
        end);
    end);
end;

function setupHangar(ctx: Variant): Variant;
var
  dollar, grid, detail, imported, urls, status, bar: Variant;
  current: String;
  tabs: procedure (const name: String);
  render: procedure;
  show: procedure (key: String);
  showImported: procedure (m: Variant);
  refresh: function: Variant;
  run: procedure (files: Variant);
begin
  dollar := ctx['$'];
  grid := CallFn(dollar, 'h-grid'); detail := CallFn(dollar, 'h-detail');
  imported := NewArr;
  current := 'c172';
  urls := NewMap; // folder -> object URL of its thumbnail

  tabs := procedure (const name: String)
    begin
      var bs := JDoc.querySelectorAll('#h-tabs [data-htab]');
      for var i := 0 to ArrLen(bs) - 1 do bs[i].classList.toggle('on', JStr(bs[i].dataset.htab) = name);
      CallFn(dollar, 'h-list').hidden := name <> 'list';
      CallFn(dollar, 'h-import').hidden := name <> 'import';
    end;
  var tbs := JDoc.querySelectorAll('#h-tabs [data-htab]');
  for var i := 0 to ArrLen(tbs) - 1 do
  begin
    var nm := JStr(tbs[i].dataset.htab);
    tbs[i].onclick := TabClick(tabs, nm);
  end;

  // the aircraft's picture in its scheme (the stills of liveries), or its plain one
  var painted := function (a: Variant): Boolean
    begin
      var id := JStr(a.id);
      result := Truthy(a.fly) and (ArrLen(ctx.liveries(a.id)) > 0) and ((id = 'c172') or (id = 'dr400') or (id = 'b747'));
    end;
  var picture := function (a: Variant): String
    begin
      if painted(a) then result := './aircraft/' + JStr(a.id) + '_' + JStr(ctx.livery(a.id)) + '.png'
      else result := './aircraft/' + JStr(a.img) + '.png';
    end;

  var tile := function (const key, title: String; img: Variant; const badge, cls: String): Variant
    begin
      var b := JDoc.createElement('button');
      b.type := 'button';
      var onc := '';
      if current = key then onc := ' on';
      b.className := 'h-tile ' + cls + onc;
      b.dataset.key := key;
      var im: String;
      if Truthy(img) then im := '<img src="' + esc(img) + '" alt="" loading="lazy" />' else im := '<i>FG</i>';
      b.innerHTML := '<span class="h-img">' + im + '</span><b>' + esc(title) + '</b><small>' + esc(badge) + '</small>';
      b.onclick := ShowClick(show, key);
      result := b;
    end;

  render := procedure
    begin
      grid.innerHTML := '';
      var h := procedure (const t: String)
        begin
          var e := JDoc.createElement('h3');
          e.textContent := t;
          grid.append(e);
        end;
      h('SkyWorld');
      var wrap1 := JDoc.createElement('div');
      wrap1.className := 'h-tiles';
      var ac := AIRCRAFT;
      for var i := 0 to ArrLen(ac) - 1 do
      begin
        var a := ac[i];
        var badge, cls: String;
        if Truthy(a.fly) then
        begin
          if JStr(CallFn(ctx.chosen)) = JStr(a.id) then badge := 'Ausgewählt' else badge := 'Fliegbar';
          cls := 'fly';
        end
        else
        begin
          badge := 'Web-Port folgt';
          cls := 'soon';
        end;
        wrap1.append(tile(JStr(a.id), JStr(a.name), picture(a), badge, cls));
      end;
      grid.append(wrap1);
      h('FlightGear (importiert: ' + IntToStr(ArrLen(imported)) + ')');
      var wrap2 := JDoc.createElement('div');
      wrap2.className := 'h-tiles';
      for var i := 0 to ArrLen(imported) - 1 do
      begin
        var m := imported[i];
        var key := 'fg:' + JStr(m.folder);
        var badge: String;
        var fitOk := Truthy(m.fit) and Truthy(m.fit.ok);
        if JStr(CallFn(ctx.chosen)) = key then badge := 'Ausgewählt'
        else if fitOk then badge := 'Fliegbar'
        else if Truthy(m.fit) then badge := 'nicht fliegbar'
        else if Truthy(m.base) then badge := 'Basis ' + JStr(BASE_NAME[m.base])
        else badge := 'nicht unterstützt';
        var cls := 'fg';
        if fitOk then cls := 'fly fg';
        wrap2.append(tile(key, JStr(m.name), urls.get(m.folder), badge, cls));
      end;
      var add := JDoc.createElement('button');
      add.type := 'button';
      add.className := 'h-tile add';
      add.innerHTML := '<span class="h-img"><i>+</i></span><b>Importieren</b><small>Ordner oder Zip</small>';
      add.onclick := procedure begin tabs('import'); end;
      wrap2.append(add);
      grid.append(wrap2);
    end;

  show := procedure (key: String)
    begin
      current := key;
      var tl := grid.querySelectorAll('.h-tile');
      for var i := 0 to ArrLen(tl) - 1 do tl[i].classList.toggle('on', JStr(tl[i].dataset.key) = key);
      if key.StartsWith('fg:') then
      begin
        var found: Variant := Undefined;
        for var i := 0 to ArrLen(imported) - 1 do
          if 'fg:' + JStr(imported[i].folder) = key then
          begin
            found := imported[i];
            break;
          end;
        showImported(found);
        exit;
      end;
      var a: Variant := Undefined;
      var ac := AIRCRAFT;
      for var i := 0 to ArrLen(ac) - 1 do if JStr(ac[i].id) = key then begin a := ac[i]; break; end;
      var f := a.facts;
      var chosen := JStr(CallFn(ctx.chosen)) = JStr(a.id);
      var badge: String;
      var okc := '';
      if Truthy(a.fly) then
      begin
        okc := 'ok';
        if chosen then badge := 'Ausgewählt' else badge := 'Fliegbar';
      end
      else badge := 'Im Original, Web-Port folgt';
      var cruise: Variant;
      if JTypeOf(f.cruise) = 'number' then cruise := fmt(f.cruise) + ' kt' else cruise := f.cruise;
      var vne: Variant := JNull;
      if Truthy(f.vne) then vne := fmt(f.vne) + ' kt';
      var paint := '';
      if painted(a) then paint := '<div class="field">Lackierung: <span id="h-lname"></span><div class="livery h-livery" id="h-livery" role="radiogroup" aria-label="Lackierung"></div></div>';
      var btnH: String;
      if Truthy(a.fly) then
      begin
        var bt: String;
        if chosen then bt := 'Zur Szenerie' else bt := 'Dieses Flugzeug fliegen';
        btnH := '<button type="button" class="sw-btn go" id="h-choose">' + bt + '</button>';
      end
      else btnH := '<p class="sub">Dieses Flugzeug gibt es im Rust-Original mit Cockpit; für den Browser wird es noch portiert.</p>';
      detail.innerHTML := #10'      <div class="h-hero"><img src="' + picture(a) + '" alt="' + esc(a.name) + '" /></div>'#10
        + '      <div class="h-head"><h4>' + esc(a.name) + '</h4><span class="h-badge ' + okc + '">' + badge + '</span></div>'#10
        + '      <p>' + esc(a.blurb) + '</p>'#10
        + '      ' + facts(Arr([Arr(['Spannweite', fmt(f.span, 1) + ' m']), Arr(['Flügelfläche', fmt(f.area, 1) + ' m²']), Arr(['Masse', massText(f.mass)]), Arr(['Antrieb', f.engines]), Arr(['Reise', cruise]), Arr(['Vne', vne])])) + #10
        + '      ' + paint + #10
        + '      <div class="sw-mbtns">' + btnH + '</div>';
      if painted(a) then
      begin
        var box := CallFn(dollar, 'h-livery');
        var lvs := ctx.liveries(a.id);
        for var i := 0 to ArrLen(lvs) - 1 do box.append(LiveryButton(ctx, a, lvs[i], key, show, render));
        var lname := '';
        var cur := ctx.livery(a.id);
        for var i := 0 to ArrLen(lvs) - 1 do if SameValue(lvs[i].id, cur) then begin lname := JStr(OrElse(lvs[i].name, '')); break; end;
        CallFn(dollar, 'h-lname').textContent := lname;
      end;
      var c := CallFn(dollar, 'h-choose');
      if Truthy(c) then
        c.onclick := procedure
          begin
            ctx.choose(a.id);
            render();
            ctx.go('scenery');
          end;
    end;

  showImported := procedure (m: Variant)
    begin
      if not Truthy(m) then
      begin
        show('c172');
        exit;
      end;
      // aircraft imported before the flight-model fit, or turned away for want
      // of a base the browser now has: fit it (again), once
      // (and those fitted before they could be drawn with their own model)
      var fit := m.fit;
      var stale := Truthy(fit) and Truthy(fit.ok) and Truthy(m.model) and Truthy(fit.summary) and IsUndef(fit.summary.ownModel);
      if (not Truthy(fit)) or ((stale or ((not Truthy(fit.ok)) and Truthy(fit.base) and Truthy(FG_BASES[fit.base]))) and not Truthy(refitted.has(m.folder))) then
      begin
        refitted.add(m.folder);
        detail.innerHTML := '<p class="sub">Passe das Flugmodell an …</p>';
        var fold := JStr(m.folder);
        fitStored(fold).then(lambda (x: Variant): Variant => refresh()).then(procedure (x: Variant)
          begin
            if current = 'fg:' + fold then show(current);
          end).catch(procedure (e: Variant) begin detail.innerHTML := '<p class="err">' + esc(e.message) + '</p>'; end);
        exit;
      end;
      var key := 'fg:' + JStr(m.folder);
      var chosen := JStr(CallFn(ctx.chosen)) = key;
      var engs := m.fdm.engines;
      var eng: String;
      if ArrLen(engs) > 0 then
      begin
        var en := ENGINE;
        var names: Variant;
        asm @names = [...new Set((@engs).map((e) => (@en)[e.type] || e.type))].join(', '); end;
        var ab := false;
        for var i := 0 to ArrLen(engs) - 1 do if Truthy(engs[i].afterburner) then ab := true;
        eng := IntToStr(ArrLen(engs)) + ' × ' + JStr(names);
        if ab then eng := eng + ' mit Nachbrenner';
      end
      else eng := '—';
      var sum := OrElse(fit.summary, NewObj);
      var thumb := urls.get(m.folder);
      var hero: String;
      if Truthy(thumb) then hero := '<img src="' + JStr(thumb) + '" alt="" />' else hero := '<i class="h-noimg">Kein Vorschaubild</i>';
      var bn := BASE_NAME;
      var badge, bcls: String;
      if Truthy(fit.ok) then
      begin
        bcls := 'ok';
        if chosen then badge := 'Ausgewählt' else badge := 'Fliegbar · Basis ' + JStr(bn[fit.base]);
      end
      else
      begin
        bcls := 'bad';
        if Truthy(fit.base) then badge := 'Basis ' + JStr(bn[fit.base]) + ' fehlt noch' else badge := 'nicht fliegbar';
      end;
      var descr := '';
      if Truthy(m.description) then descr := '<p>' + esc(m.description.slice(0, 500)) + '</p>';
      var kind := JStr(m.fdm.kind);
      var fdmName: String;
      if kind = 'jsb' then fdmName := 'JSBSim' else if kind = 'yasim' then fdmName := 'YASim' else fdmName := JStr(OrElse(m.fdm.kind, '?'));
      var span := Coalesce(sum.spanM, m.fdm.spanM);
      var vars := '';
      for var i := 0 to ArrLen(m.variants) - 1 do
      begin
        if i > 0 then vars := vars + ', ';
        vars := vars + JStr(m.variants[i].id);
      end;
      var rows := Arr([
        Arr(['Ordner', m.folder]),
        Arr(['Autor', OrElse(m.author, '—')]),
        Arr(['Flugmodell', fdmName + ' (' + JStr(OrElse(m.fdm.aero, '?')) + ')']),
        Arr(['Antrieb', eng]),
        Arr(['Spannweite', nullIf(IsFiniteJS(span), fmt(span, 1) + ' m')]),
        Arr(['Masse', massText(Coalesce(sum.massKg, m.fdm.emptyKg))]),
        Arr(['Überziehen', nullIf(IsFiniteJS(sum.stallKt), fmt(sum.stallKt) + ' kt')]),
        Arr(['Höchstfahrt', nullIf(IsFiniteJS(sum.vmaxKt), fmt(sum.vmaxKt) + ' kt')]),
        Arr(['Varianten', vars]),
        Arr(['Status', OrElse(m.status, JNull)]),
        Arr(['Lizenz', m.license]),
        Arr(['Dateien', fmt(m.files) + ' (' + fmt(JNum(m.bytes) / 1e6, 1) + ' MB, ' + fmt(m.skipped) + ' ausgelassen)'])]);
      var bname := esc(OrElse(bn[fit.base], 'Basis'));
      var notes: String;
      if Truthy(fit.ok) then
      begin
        var li := '';
        for var i := 0 to ArrLen(fit.notes) - 1 do li := li + '<li>' + esc(fit.notes[i]) + '</li>';
        var own: String;
        if Truthy(sum.ownModel) then own := 'Es fliegt mit seinen eigenen Massen, Flügeln, Widerständen, seinem Triebwerk und Fahrwerk und wird mit seinem eigenen FlightGear-3D-Modell gezeichnet (Instrumente und Klang der ' + bname + '; sein Cockpit ist nicht per Maus bedienbar).'
        else own := 'Es fliegt mit seinen eigenen Massen, Flügeln, Widerständen und seinem Triebwerk, sieht aber aus wie die ' + bname + ' und hat ihr Cockpit (seine Dateien nennen kein 3D-Modell).';
        notes := '<details class="h-notes"><summary>Angepasstes Flugmodell</summary><ul>' + li + '</ul></details>'#10'        <p class="sub">' + own + '</p>';
      end
      else notes := '<p class="sub">' + esc(OrElse(fit.why, m.why)) + '</p>';
      var flyB := '';
      if Truthy(fit.ok) then
      begin
        var ft: String;
        if chosen then ft := 'Zur Szenerie' else ft := 'Dieses Flugzeug fliegen';
        flyB := '<button type="button" class="sw-btn go" id="h-fly">' + ft + '</button>';
      end;
      detail.innerHTML := #10'      <div class="h-hero">' + hero + '</div>'#10
        + '      <div class="h-head"><h4>' + esc(m.name) + '</h4><span class="h-badge ' + bcls + '">' + badge + '</span></div>'#10
        + '      ' + descr + #10
        + '      ' + facts(rows) + #10
        + '      ' + notes + #10
        + '      <div class="sw-mbtns">' + flyB + '<button type="button" class="sw-btn ghost" id="h-remove">Entfernen</button></div>';
      var fly := CallFn(dollar, 'h-fly');
      if Truthy(fly) then
        fly.onclick := procedure
          begin
            ctx.choose(key);
            render();
            ctx.go('scenery');
          end;
      var rm := CallFn(dollar, 'h-remove');
      var armed := false;
      var fold := JStr(m.folder);
      rm.onclick := function: Variant
        begin
          if not armed then
          begin
            armed := true;
            rm.textContent := 'Wirklich entfernen?';
            rm.classList.add('danger');
            exit(JPromiseCtor.resolve());
          end;
          if JStr(CallFn(ctx.chosen)) = key then ctx.choose('c172');
          result := removeAircraft(fold).then(lambda (x: Variant): Variant => refresh()).then(procedure (x: Variant) begin show('c172'); end);
        end;
    end;

  refresh := function: Variant
    begin
      result := listAircraft.then(function (list: Variant): Variant
        begin
          imported := list;
          // the thumbnails one after another
          var chain := JPromiseCtor.resolve();
          for var i := 0 to ArrLen(imported) - 1 do chain := ThumbStep(chain, imported[i], urls);
          result := chain.then(procedure (x: Variant) begin render(); end);
        end);
    end;

  // ---------------------------------------------------------------- import
  status := CallFn(dollar, 'h-status'); bar := CallFn(dollar, 'h-bar');
  run := procedure (files: Variant)
    begin
      if ArrLen(files) = 0 then exit;
      status.className := 'h-status';
      status.textContent := 'Lese …';
      bar.hidden := false;
      bar.value := 0;
      var prog := procedure (t, p: Variant)
        begin
          status.textContent := t;
          bar.value := p;
        end;
      var progV: Variant;
      asm @progV = @prog; end;
      var ok := function (done: Variant): Variant
        begin
          result := refresh().then(procedure (x: Variant)
            begin
              status.className := 'h-status ok';
              var names := '';
              for var i := 0 to ArrLen(done) - 1 do
              begin
                if i > 0 then names := names + ', ';
                names := names + JStr(done[i].name);
              end;
              status.textContent := 'Importiert: ' + names;
              tabs('list');
              show('fg:' + JStr(done[0].folder));
            end);
        end;
      var fail := procedure (e: Variant)
        begin
          status.className := 'h-status bad';
          status.textContent := e.message;
        end;
      var okv, failv: Variant;
      asm @okv = @ok; @failv = @fail; end;
      importFiles(files, progV).then(okv).catch(failv).then(procedure (x: Variant) begin bar.hidden := true; end);
    end;
  var fromInput := function (inp: Variant): Variant
    begin
      asm @result = [...(@inp).files].map((f) => ({ path: f.webkitRelativePath || f.name, file: f })); end;
    end;
  CallFn(dollar, 'h-dir').onchange := procedure (e: Variant)
    begin
      run(fromInput(e.target));
      e.target.value := '';
    end;
  CallFn(dollar, 'h-zip').onchange := procedure (e: Variant)
    begin
      run(fromInput(e.target));
      e.target.value := '';
    end;
  CallFn(dollar, 'h-pick-dir').onclick := procedure begin CallFn(dollar, 'h-dir').click(); end;
  CallFn(dollar, 'h-pick-zip').onclick := procedure begin CallFn(dollar, 'h-zip').click(); end;
  var drop := CallFn(dollar, 'h-drop');
  drop.addEventListener('dragover', procedure (e: Variant)
    begin
      e.preventDefault();
      drop.classList.add('over');
    end);
  drop.addEventListener('dragleave', procedure begin drop.classList.remove('over'); end);
  drop.addEventListener('drop', procedure (e: Variant)
    begin
      e.preventDefault();
      drop.classList.remove('over');
      filesFromDrop(e.dataTransfer).then(procedure (fs: Variant) begin run(fs); end);
    end);

  refresh().then(procedure (x: Variant) begin show('c172'); end);
  var rv: Variant;
  asm @rv = @refresh; end;
  result := O(['refresh', rv, 'show', boxProc(procedure begin show(current); end)]);
end;

end.
