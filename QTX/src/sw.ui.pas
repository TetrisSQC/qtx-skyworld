unit sw.ui;

// 1:1 port of NativeJS/src/ui.js
// The SkyWorld menu around the live world (index.html #menu): icons, the
// panes behind the cards and tabs, the weather picker with its drawn
// preview, the scenery thumbnail and the status bar. main owns what the
// buttons do; this unit only draws and switches.
// The weather `w` handed in is anything with clouds, rainSet, storms, haze
// (a TWeather or a preset object): a Variant.

interface

uses
  qtx.sysutils, sw.js, sw.math;

// Put the icon markup into every [data-icon] in root (nil/undefined: document).
procedure icons(root: Variant); overload;
procedure icons; overload;
// Show one pane of the left column ('home' = the cards); returns its name.
function showPane(const name: String): String;
// A little picture of the sky a weather makes: cover, base, rain, storms, haze, time of day.
procedure drawSky(cv, w: Variant; hour: Float = 12);
// The weather icon of the status bar: sun, cloud, rain, storm.
procedure drawWxIcon(cv, w: Variant; hour: Float);
// German words for the sky.
function skyWords(w: Variant): String;
// Hours as "hh:mm".
function hhmm(h: Float): String;

implementation

// Stroke icons, 24 x 24 (drawn for this page): pure data, kept as the JS literal.
var gIcons: Variant;
function ICON_TABLE: Variant;
begin
  if not Truthy(gIcons) then
    asm @gIcons = {
  play: '<path d="M7 4.5v15l12-7.5z" fill="currentColor" stroke="none"/>',
  gear: '<circle cx="12" cy="12" r="3.2"/><path d="M12 2.8v2.4M12 18.8v2.4M2.8 12h2.4M18.8 12h2.4M5.5 5.5l1.7 1.7M16.8 16.8l1.7 1.7M5.5 18.5l1.7-1.7M16.8 7.2l1.7-1.7"/><circle cx="12" cy="12" r="6.6"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/>',
  power: '<path d="M12 3v8"/><path d="M6.6 6.9a8 8 0 1 0 10.8 0"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4.4 3.6-7 8-7s8 2.6 8 7"/>',
  chev: '<path d="M9 5l7 7-7 7"/>',
  back: '<path d="M15 5l-7 7 7 7"/>',
  up: '<path d="M6 15l6-6 6 6"/>',
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.6 2.6 3.8 5.6 3.8 9s-1.2 6.4-3.8 9c-2.6-2.6-3.8-5.6-3.8-9S9.4 5.6 12 3z"/><path d="M4.6 7.5h14.8M4.6 16.5h14.8"/>',
  plane: '<path d="M21 4.5c-.9-.9-2.4-.8-3.3.1L14 8.3 5.5 5.8 4 7.3l6.9 4.4-3.3 3.4-2.6-.4-1.2 1.2 3.4 1.6 1.6 3.4 1.2-1.2-.4-2.6 3.4-3.3 4.4 6.9 1.5-1.5-2.5-8.5 3.7-3.7c.9-.9 1-2.4.1-3.3z" fill="currentColor" stroke="none"/>',
  route: '<path d="M7 3.5a4 4 0 0 1 4 4c0 3-4 7-4 7s-4-4-4-7a4 4 0 0 1 4-4z"/><circle cx="7" cy="7.5" r="1.3"/><path d="M7 17.5c1 2 2.5 3 5 3h2.5a3 3 0 0 0 0-6H12a3 3 0 0 1 0-6h1"/><circle cx="18" cy="8.5" r="1.8"/>',
  replay: '<path d="M3.5 12a8.5 8.5 0 1 0 2.5-6"/><path d="M3 3.5v4.5h4.5"/><path d="M10 8.8v6.4l5.2-3.2z" fill="currentColor" stroke-linejoin="round"/>',
  bars: '<path d="M5 20v-6M12 20V9M19 20V4" stroke-width="4" stroke-linecap="butt"/>',
  exit: '<path d="M14 4H6a1.5 1.5 0 0 0-1.5 1.5v13A1.5 1.5 0 0 0 6 20h8"/><path d="M10 12h11M17 8l4 4-4 4"/>',
  sun: '<circle cx="12" cy="12" r="4.2" fill="#ffc83d" stroke="#ffc83d"/><path d="M12 2.5v2.2M12 19.3v2.2M2.5 12h2.2M19.3 12h2.2M5.3 5.3l1.6 1.6M17.1 17.1l1.6 1.6M5.3 18.7l1.6-1.6M17.1 6.9l1.6-1.6" stroke="#ffc83d"/>',
  sunsmall: '<circle cx="12" cy="12" r="3.6" fill="#ffc83d" stroke="#ffc83d"/><path d="M12 4v2M12 18v2M4 12h2M18 12h2M6.3 6.3l1.4 1.4M16.3 16.3l1.4 1.4M6.3 17.7l1.4-1.4M16.3 7.7l1.4-1.4" stroke="#ffc83d"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3.5 2"/>',
  volume: '<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" fill="currentColor"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/>',
  cloudrain: '<path d="M7 15.5a4 4 0 0 1-.4-8 5.5 5.5 0 0 1 10.6 1.3 3.4 3.4 0 0 1-.2 6.7z" fill="#dfe7f2" stroke="#dfe7f2"/><path d="M8.5 18l-1 2.5M12.5 18l-1 2.5M16.5 18l-1 2.5" stroke="#5aa9ff"/>',
  download: '<path d="M12 4v11M7.5 10.5L12 15l4.5-4.5M5 19.5h14"/>',
  hangar: '<path d="M2.5 20.5V10L12 4l9.5 6v10.5"/><path d="M6.5 20.5v-7h11v7"/><path d="M6.5 16.5h11"/>',
  search: '<circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  minus: '<path d="M5 12h14"/>',
  layers: '<path d="m12 3 9 5-9 5-9-5 9-5z"/><path d="m3 13 9 5 9-5"/>',
  pin: '<path d="M12 21s-6.5-6.2-6.5-11a6.5 6.5 0 0 1 13 0c0 4.8-6.5 11-6.5 11z"/><circle cx="12" cy="10" r="2.3"/>',
  mountain: '<path d="M2.5 19.5l7-12 4 6.5 2.5-3.5 5.5 9z"/><path d="M7.4 11.1l2.1 1.4 2-1.6"/>',
  signal: '<path d="M4.5 9.5a11 11 0 0 1 15 0M7.3 12.5a7 7 0 0 1 9.4 0M10 15.4a3 3 0 0 1 4 0" stroke="#ffc83d"/><circle cx="12" cy="18.3" r="1.2" fill="#ffc83d" stroke="#ffc83d"/>',
  monitor: '<rect x="3" y="4.5" width="18" height="12" rx="1.5"/><path d="M9 20h6M12 16.5V20"/>',
  full: '<path d="M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5"/>',
  wing: '<svg viewBox="0 0 96 48" aria-hidden="true"><defs><linearGradient id="swg" x1="0" x2="1"><stop offset="0" stop-color="#1f6fe0"/><stop offset="1" stop-color="#5fb4ff"/></linearGradient></defs><path d="M4 40c18-4 44-16 88-38-14 14-30 26-46 33 10-1 20-3 30-6-22 10-46 15-72 11z" fill="url(#swg)"/><path d="M10 31c14-3 30-9 46-17-12 9-26 15-46 17z" fill="#8fd0ff" opacity=".85"/></svg>',
};; end;
  result := gIcons;
end;

procedure icons;
begin
  icons(JDoc);
end;

procedure icons(root: Variant);
begin
  if IsNullish(root) then root := JDoc;
  var tbl := ICON_TABLE;
  var els := root.querySelectorAll('[data-icon]');
  for var i := 0 to ArrLen(els) - 1 do
  begin
    var el := els[i];
    var k := el.dataset.icon;
    var ic := tbl[k];
    if not Truthy(ic) then continue;
    el.classList.add('ic');
    var ps := JStr(ic);
    if ps.StartsWith('<svg') then el.innerHTML := ps
    else el.innerHTML := '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + ps + '</svg>';
  end;
end;

function showPane(const name: String): String;
begin
  var menu := JDoc.getElementById('menu');
  var found := false;
  var els := menu.querySelectorAll('[data-pane]');
  for var i := 0 to ArrLen(els) - 1 do
  begin
    var el := els[i];
    var on := JStr(el.dataset.pane) = name;
    el.hidden := not on;
    found := found or on;
  end;
  if not found then exit(showPane('home'));
  menu.dataset.pane := name;
  result := name;
end;

// ---------------------------------------------------------------- drawn weather
type
  TRgb = array of Integer;

function mix(const a, b: TRgb; t: Float): TRgb;
begin
  result := [];
  for var i := 0 to a.Length - 1 do result.Add(Round(MathRound(a[i] + (b[i] - a[i]) * t)));
end;

function css(const c: TRgb; a: Float = 1): String;
begin
  result := 'rgba(' + IntToStr(c[0]) + ',' + IntToStr(c[1]) + ',' + IntToStr(c[2]) + ',' + JStr(a) + ')';
end;

function rgb(r, g, b: Integer): TRgb;
begin
  result := [r, g, b];
end;

function numOr(v: Variant; d: Float): Float;
begin
  if IsNullish(v) then result := d else result := JNum(v);
end;

procedure drawSky(cv, w: Variant; hour: Float = 12);
var
  g: Variant;
  WW, HH: Float;
  s: Float;
begin
  g := cv.getContext('2d');
  WW := JNum(cv.width); HH := JNum(cv.height);
  var day := Max(0, Min(1, 1 - Abs(hour - 13) / 7.5));
  var dusk := Max(0, 1 - Abs(Abs(hour - 13) - 6.5) / 1.6);
  var cover := Min(Max(numOr(w.clouds, 0.4), 0), 1);
  var rain := numOr(w.rainSet, 0);
  var storms := numOr(w.storms, 0);
  var grey := Min(1, cover * 0.8 + rain * 0.6);
  var top := mix(rgb(18, 26, 48), rgb(52, 118, 210), day); var bot := mix(rgb(30, 40, 64), rgb(160, 200, 235), day);
  top := mix(top, rgb(110, 118, 128), grey * day);
  bot := mix(bot, rgb(170, 176, 182), grey * day);
  if dusk > 0 then bot := mix(bot, rgb(250, 160, 90), dusk * (1 - grey * 0.7));
  var sky := g.createLinearGradient(0, 0, 0, HH);
  sky.addColorStop(0, css(top));
  sky.addColorStop(1, css(bot));
  g.fillStyle := sky;
  g.fillRect(0, 0, WW, HH);
  // sun
  if (day > 0.05) or (dusk > 0.2) then
  begin
    var sx := WW * (0.15 + 0.7 * RT((hour - 6) / 12)); var sy := HH * (0.75 - 0.5 * day);
    var rg := g.createRadialGradient(sx, sy, 0, sx, sy, 34);
    rg.addColorStop(0, css(rgb(255, 240, 200), 0.95 * (1 - grey)));
    rg.addColorStop(1, css(rgb(255, 220, 160), 0));
    g.fillStyle := rg;
    g.fillRect(0, 0, WW, HH);
  end;
  // mountains
  var hill := procedure (y0, amp, seed: Float)
    begin
      g.beginPath();
      g.moveTo(0, HH);
      var x := 0;
      while x <= WW do
      begin
        g.lineTo(x, y0 - amp * (0.5 + 0.5 * Sin(x * 0.031 + seed) * Sin(x * 0.013 + seed * 2)));
        x := x + 6;
      end;
      g.lineTo(WW, HH);
      g.fill();
    end;
  g.fillStyle := css(mix(rgb(40, 48, 64), rgb(96, 112, 128), day));
  hill(HH * 0.78, 26, 1.3);
  g.fillStyle := css(mix(rgb(24, 30, 40), rgb(58, 78, 70), day));
  hill(HH * 0.92, 14, 4.1);
  // clouds: puffs, more and darker with cover, towers with storms
  s := 7;
  var rnd := function: Float
    begin
      s := FMod(s * 16807, 2147483647);
      result := s / 2147483647;
    end;
  var n := Round(MathRound(4 + cover * 18));
  for var i := 0 to n - 1 do
  begin
    var x := rnd() * WW; var y := HH * (0.12 + rnd() * 0.42); var r := 10 + rnd() * 18 + cover * 10;
    var tall := (storms > 0.3) and (rnd() < storms * 0.5);
    var c := mix(rgb(250, 250, 252), rgb(120, 126, 136), grey);
    var shade: TRgb;
    if dusk > 0 then shade := mix(c, rgb(255, 190, 150), dusk * 0.4) else shade := c;
    var kn := 3;
    if tall then kn := 6;
    for var k := 0 to kn - 1 do
    begin
      var cr := r * (0.6 + rnd() * 0.5);
      var cy: Float;
      if tall then cy := y - k * r * 0.55 else cy := y + (rnd() - 0.5) * r * 0.3;
      var gr := g.createRadialGradient(x + (rnd() - 0.5) * r, cy, 0, x, cy, cr * 1.4);
      gr.addColorStop(0, css(mix(shade, rgb(255, 255, 255), 0.2 * day), 0.9 * Max(day, 0.35)));
      gr.addColorStop(1, css(shade, 0));
      g.fillStyle := gr;
      g.fillRect(x - cr * 2, cy - cr * 2, cr * 4, cr * 4);
    end;
  end;
  // rain
  if rain > 0.02 then
  begin
    g.strokeStyle := css(rgb(200, 215, 235), 0.35);
    g.lineWidth := 1;
    var i := 0;
    while i < 60 * rain do
    begin
      var x := rnd() * WW; var y := HH * 0.4 + rnd() * HH * 0.6;
      g.beginPath();
      g.moveTo(x, y);
      g.lineTo(x - 3, y + 9);
      g.stroke();
      i := i + 1;
    end;
  end;
  // haze
  var hz := Min(Max((numOr(w.haze, 1) - 1) / 6, 0), 0.6);
  if hz > 0 then
  begin
    g.fillStyle := css(mix(rgb(150, 155, 160), rgb(220, 225, 230), day), hz);
    g.fillRect(0, 0, WW, HH);
  end;
end;

procedure drawWxIcon(cv, w: Variant; hour: Float);
begin
  var g := cv.getContext('2d');
  var WW := JNum(cv.width); var HH := JNum(cv.height);
  g.clearRect(0, 0, WW, HH);
  var night := (hour < 6) or (hour > 20.5);
  var cover := numOr(w.clouds, 0.4); var rain := numOr(w.rainSet, 0);
  if cover < 0.85 then
  begin
    if night then
    begin
      g.fillStyle := '#e8edf5';
      g.beginPath();
      g.arc(18, 16, 10, 0, PI * 2);
      g.fill();
      g.fillStyle := '#1b2230';
      g.beginPath();
      g.arc(23, 12, 9, 0, PI * 2);
      g.fill();
    end
    else
    begin
      g.fillStyle := '#ffc83d';
      g.strokeStyle := '#ffc83d';
      g.lineWidth := 2.5;
      g.beginPath();
      g.arc(19, 16, 8, 0, PI * 2);
      g.fill();
      for var k := 0 to 7 do
      begin
        var a := (k / 8) * PI * 2;
        g.beginPath();
        g.moveTo(19 + Cos(a) * 11, 16 + Sin(a) * 11);
        g.lineTo(19 + Cos(a) * 14, 16 + Sin(a) * 14);
        g.stroke();
      end;
    end;
  end;
  if cover > 0.15 then
  begin
    if rain > 0 then g.fillStyle := '#c9d3df' else g.fillStyle := '#f2f5f9';
    var pf: TFloatArray := [26, 30, 9, 36, 26, 11, 45, 31, 8, 34, 33, 9];
    for var k := 0 to 3 do
    begin
      g.beginPath();
      g.arc(pf[3 * k], pf[3 * k + 1], pf[3 * k + 2], 0, PI * 2);
      g.fill();
    end;
  end;
  if rain > 0 then
  begin
    g.strokeStyle := '#5aa9ff';
    g.lineWidth := 2;
    var xs: TIntArray := [28, 36, 44];
    for var x in xs do
    begin
      g.beginPath();
      g.moveTo(x, 40);
      g.lineTo(x - 2, 44);
      g.stroke();
    end;
  end;
end;

function skyWords(w: Variant): String;
begin
  var c := numOr(w.clouds, 0);
  var rs := numOr(w.rainSet, 0);
  if (numOr(w.storms, 0) > 0.6) and (rs > 0) then exit('Gewitter');
  if rs > 0.45 then exit('Regen');
  if rs > 0 then exit('Leichter Regen');
  if c < 0.1 then exit('Klar');
  if c < 0.35 then exit('Leicht bewölkt');
  if c < 0.65 then exit('Wolkig');
  if c < 0.9 then exit('Stark bewölkt');
  result := 'Bedeckt';
end;

function hhmm(h: Float): String;
begin
  var m := Round(MathRound(FMod(FMod(h, 24) + 24, 24) * 60));
  result := PadStart(IntToStr((m div 60) mod 24), 2, '0') + ':' + PadStart(IntToStr(m mod 60), 2, '0');
end;

end.
