unit sw.weather_ui;

// 1:1 port of NativeJS/src/weather_ui.js
// Weather settings panel (German), the web counterpart of weather.rs `card`:
// presets, sky (cover, base, thickness, mid-level cloud, haze), wind (speed,
// direction, gusts), rain, snow and storms placed by hand, and a live-weather
// button (Open-Meteo). opts.here() -> {pos (planet frame), heading (deg)}.
//
//   buildWeatherUI(el, weather, O(['where', function: [latDeg, lonDeg]]))
//
// Uses the page's existing styles (label, input[type=range], button). Returns
// { refresh() } (a JS object) to re-read the sliders after a change from elsewhere.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.weather;

function buildWeatherUI(el: Variant; weather: TWeather; opts: Variant): Variant;

implementation

function KT: Float; begin result := 1.94384; end;

type
  TGetF = function: Float;
  TSetF = procedure (v: Float);
  TFmtF = function (v: Float): String;

// h(tag, props, ...kids)
function h(const tag: String; props: Variant; kids: Variant): Variant;
begin
  result := JDoc.createElement(tag);
  if Truthy(props) then ObjAssign(result, props);
  for var i := 0 to ArrLen(kids) - 1 do result.append(kids[i]);
end;

function pct(v: Float): String;
begin
  result := JStr(MathRound(v * 100)) + ' %';
end;

function boxProc(p: procedure): Variant;
begin
  asm @result = @p; end;
end;

const
  BTN_CSS = 'width:auto;margin:0;padding:5px 10px;font-size:12px;font-weight:500;background:#ffffff1c;color:var(--fg)';

// one preset chip (a function per chip: closures in a loop share their variables)
function presetChip(weather: TWeather; const name, lbl: String; refresh: Variant): Variant;
begin
  var b := h('button', O(['type', 'button', 'textContent', lbl]), NewArr);
  b.dataset.preset := name;
  b.style.cssText := BTN_CSS;
  b.onclick := procedure
    begin
      weather.preset(name);
      CallFn(refresh);
    end;
  result := b;
end;

function buildWeatherUI(el: Variant; weather: TWeather; opts: Variant): Variant;
var
  summary, chips, rows, refreshV, snowSel, btns, status, live: Variant;
  w: TWeather;
begin
  if IsNullish(opts) then opts := NewObj;
  w := weather;
  el.innerHTML := '';
  rows := NewArr;
  var refresh := procedure
    begin
      for var i := 0 to ArrLen(rows) - 1 do CallFn(rows[i]);
      summary.textContent := w.summary;
      var cur: Variant := JNull;
      if not w.live then cur := w.presetName;
      var ch := chips.children;
      for var i := 0 to ArrLen(ch) - 1 do
      begin
        var b := ch[i];
        var &on := SameValue(b.dataset.preset, cur);
        if &on then b.style.background := 'var(--acc)' else b.style.background := '#ffffff1c';
        if &on then b.style.color := '#0b1a10' else b.style.color := 'var(--fg)';
      end;
    end;
  refreshV := boxProc(refresh);

  summary := h('p', O(['className', 'sub']), NewArr);
  el.append(h('h2', O(['textContent', 'Wetter']), NewArr), summary);

  // presets
  chips := h('div', O(['className', 'wx-presets']), NewArr);
  chips.style.cssText := 'display:flex;flex-wrap:wrap;gap:6px;margin:6px 0 4px';
  for var p in PRESETS do chips.append(presetChip(w, p.name, p.&label, refreshV));
  el.append(chips);

  var slider := function (const lbl: String; min, max, stp: Float; get: TGetF; setv: TSetF; fmt: TFmtF): Variant
    begin
      var val := h('span', NewObj, NewArr);
      var inp := h('input', O(['type', 'range', 'min', min, 'max', max, 'step', stp]), NewArr);
      inp.oninput := procedure
        begin
          setv(JNum(inp.value));
          w.live := false;
          w.clearRadar;
          refresh();
        end;
      var lab := h('label', NewObj, Arr([lbl + ': ', val, inp]));
      rows.push(boxProc(procedure
        begin
          inp.value := get();
          val.textContent := fmt(get());
        end));
      result := lab;
    end;

  el.append(h('h3', O(['textContent', 'Himmel']), NewArr));
  el.append(
    slider('Bewölkung', 0, 1, 0.01, lambda: Float => w.clouds, procedure (v: Float) begin w.clouds := v; end, pct),
    slider('Wolkenuntergrenze', 300, 4000, 50, lambda: Float => w.cloudBase, procedure (v: Float) begin w.cloudBase := v; end,
      lambda (v: Float): String => JStr(MathRound(v)) + ' m (' + JStr(MathRound(v * 3.28084 / 100) * 100) + ' ft)'),
    slider('Wolkendicke', 500, 8000, 50, lambda: Float => w.cloudDepth, procedure (v: Float) begin w.cloudDepth := v; end, lambda (v: Float): String => JStr(MathRound(v)) + ' m'),
    slider('Quellbewölkung (Türme)', 0, 1, 0.01, lambda: Float => w.storms, procedure (v: Float) begin w.storms := v; end, pct),
    slider('Mittelhohe Wolken', 0, 1, 0.01, lambda: Float => w.alto, procedure (v: Float) begin w.alto := v; end, pct),
    // haze on a log scale 0.2..40
    slider('Dunst', 0, 1, 0.005, lambda: Float => Ln(w.haze / 0.2) / Ln(RT(200)), procedure (v: Float) begin w.haze := 0.2 * Pow(200, v); end,
      lambda (v: Float): String => Fixed(w.haze, 1) + '× · Sicht ~' + JStr(MathRound(w.visibilityKm)) + ' km'));

  el.append(h('h3', O(['textContent', 'Wind']), NewArr));
  el.append(
    slider('Geschwindigkeit', 0, 50, 1, lambda: Float => MathRound(w.windSpeed * KT), procedure (v: Float) begin w.windSpeed := v / KT; end, lambda (v: Float): String => JStr(MathRound(v)) + ' kt'),
    slider('Aus Richtung', 0, 359, 1, lambda: Float => w.windFrom, procedure (v: Float) begin w.windFrom := v; end,
      lambda (v: Float): String => PadStart(JStr(MathRound(v)), 3, '0') + '° ' + compass(v)),
    slider('Böen', 0, 1, 0.01, lambda: Float => w.gusts, procedure (v: Float) begin w.gusts := v; end, pct));

  // rain, snow, thunderstorms
  el.append(h('h3', O(['textContent', 'Niederschlag und Gewitter']), NewArr));
  el.append(
    slider('Regen (Regengebiet)', 0, 1, 0.05, lambda: Float => JNum(Coalesce(w.rainSet, 0)),
      procedure (v: Float) begin if v > 0 then w.rainSet := v else w.rainSet := JNull; end,
      function (v: Float): String begin if v > 0 then result := pct(v) else result := 'aus'; end));
  snowSel := h('select', NewObj, NewArr);
  var snowOpts: TStrArray := ['auto', 'Schnee nach Jahreszeit und Höhe', 'off', 'Kein Schnee am Boden', 'always', 'Überall Schnee'];
  for var i := 0 to 2 do snowSel.append(h('option', O(['value', snowOpts[2 * i], 'textContent', snowOpts[2 * i + 1]]), NewArr));
  snowSel.onchange := procedure
    begin
      w.snowMode := JStr(snowSel.value);
      refresh();
    end;
  rows.push(boxProc(procedure begin snowSel.value := w.snowMode; end));
  el.append(h('label', NewObj, Arr(['Schnee: ', snowSel])));
  // storms placed by hand, relative to the aircraft (or the selected airport)
  btns := h('div', NewObj, NewArr);
  btns.style.cssText := 'display:flex;flex-wrap:wrap;gap:6px;margin:6px 0';
  var btn := procedure (const text: String; fn: procedure (at: Variant))
    begin
      var b := h('button', O(['type', 'button', 'textContent', text]), NewArr);
      b.style.cssText := BTN_CSS;
      b.onclick := procedure
        begin
          if not Truthy(opts.here) then exit;
          var at := CallFn(opts.here);
          if not Truthy(at) then exit;
          fn(at);
          w.live := false;
          w.clearRadar;
          refresh();
        end;
      btns.append(b);
    end;
  btn('Gewitter voraus (15 km)', procedure (at: Variant) begin w.placeStorm(TVec(at.pos), 15, JNum(at.heading), 8); end);
  btn('Superzelle voraus (25 km)', procedure (at: Variant) begin w.placeStorm(TVec(at.pos), 25, JNum(at.heading), 10, 'supercell'); end);
  btn('Böenlinie voraus (30 km)', procedure (at: Variant) begin w.placeSquall(TVec(at.pos), 30, JNum(at.heading), 100); end);
  btn('Blitz in der Nähe', procedure (at: Variant)
    begin
      var km := 2 + Rand * 3;
      w.strike('ground', km, JNum(at.heading) + (Rand - 0.5) * 120);
    end);
  btn('Gewitter entfernen', procedure (at: Variant) begin w.clearPlaced; end);
  el.append(btns);

  // live weather
  status := h('p', O(['className', 'sub']), NewArr);
  live := h('button', O(['type', 'button', 'textContent', 'Echtes Wetter laden (METAR, Open-Meteo)']), NewArr);
  live.onclick := function: Variant
    begin
      result := JPromiseCtor.resolve();
      var at: Variant := Undefined;
      if Truthy(opts.where) then at := CallFn(opts.where);
      if not Truthy(at) then
      begin
        status.textContent := 'Keine Position bekannt.';
        exit;
      end;
      live.disabled := true;
      status.textContent := 'Lade Wetter …';
      var ok := procedure (x: Variant) begin status.textContent := 'Live: ' + w.liveInfo; end;
      var fail := procedure (e: Variant) begin status.textContent := 'Fehler: ' + JStr(e.message); end;
      var okv, failv: Variant;
      asm @okv = @ok; @failv = @fail; end;
      var lp: Variant;
      try
        lp := w.loadLive(JNum(at[0]), JNum(at[1]));
      except
        on e: Exception do
        begin
          asm @lp = Promise.reject(@e); end;
        end;
      end;
      result := lp.then(okv, failv).then(procedure
        begin
          live.disabled := false;
          refresh();
        end);
    end;
  el.append(live, status);

  w.onChange.push(refreshV);
  refresh();
  result := O(['refresh', refreshV]);
end;

end.
