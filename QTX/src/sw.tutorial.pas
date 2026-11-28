unit sw.tutorial;

// 1:1 port of NativeJS/src/tutorial.js
// The flight school: guided lessons in steps, each checked live against the
// aircraft (cold start, take-off, turns and trim, approach and landing). A
// lesson's scenario is a mission-style start (sw.mission), the steps say what
// to do and which keys do it. TTutorialRunner is the logic; TTutorialPanel shows it.
//
// LESSONS stays the JS literal (generated from tutorial.js by tools/gen_tutorial.py):
// the lessons are data with one-line check(s, st) / start(s, st) arrow functions.
// Step: { text, keys: [labels], check(s, st) -> bool, hold?: s (the check must
// stay true this long), start?(s, st) }. s: the sample (main tutorialSample): plane,
// cam, agl (m), ias, gs (kt), vs (ft/min), hdg, pitch, bank (deg).

interface

uses
  qtx.sysutils, sw.js;

function LESSONS: Variant;

type
  TTutorialRunner = class
  public
    l: Variant;
    i: Integer;
    held: Float;
    st: Variant;
    started, done: Boolean;
    // JS null: ''
    failed: String;
    flash: Float;
    constructor Create(lesson: Variant);
    // JS getter `step`
    function step: Variant;
    // the step's text with its numbers filled in
    function text: String;
    procedure skip;
    procedure next;
    procedure update(dt: Float; s: Variant);
    function progress: Float;
  end;

  TTutorialPanel = class
  public
    el: Variant;
    lastKey: String;
    // opts {onSkip, onQuit, onNext}: JS functions
    constructor Create(opts: Variant);
    procedure show(&on: Boolean);
    procedure render(r: TTutorialRunner; hasNext: Boolean);
  end;

// ---------------------------------------------------------------- lessons done (this browser)
function lessonsDone: Variant;
procedure markDone(const id: String);

implementation

var gLessons: Variant;

function LESSONS: Variant;
begin
  if not Truthy(gLessons) then
  asm
    const FT = 0.3048;
    const angDiff = (a, b) => ((a - b + 540) % 360) - 180;
    @gLessons = [
  {
    id: 'l-start', title: '1 · Cockpit und Kaltstart', minutes: 5,
    desc: 'Im Cockpit umsehen und den Motor einer kalten Cessna anlassen: Hauptschalter, Gemisch, Zündung, Anlasser.',
    scenario: { start: { type: 'runway', airport: 'EDFE', runway: '26', cold: true }, tod: 10, weather: 'few' },
    steps: [
      { text: 'Willkommen in der Cessna 172 in Egelsbach. Wechsle ins Cockpit.', keys: ['C'], check: (s) => s.cam === 'cockpit' },
      { text: 'Sieh dich um: Maus gedrückt halten und ziehen. Das Mausrad zoomt. Schau einmal zur Seite aus dem Fenster.', keys: ['Maus ziehen'], check: (s) => Math.abs(s.lookYaw) > 0.6 },
      { text: 'Schau wieder nach vorn auf das Instrumentenbrett.', keys: ['Maus ziehen'], check: (s) => Math.abs(s.lookYaw) < 0.25 },
      { text: 'Schalte den Hauptschalter (Batterie) ein. Du kannst auch auf den roten Schalter links unten im Cockpit klicken.', keys: ['Einfg'], check: (s) => s.plane.sys.elec.master },
      { text: 'Gemisch auf voll reich: den roten Knopf ganz hineinschieben.', keys: ['Bild ↑'], check: (s) => s.plane.mixture > 0.95 },
      { text: 'Zündung (Magnete) einschalten.', keys: ['I'], check: (s) => s.plane.ignition },
      { text: 'Anlasser: halte O gedrückt, bis der Motor läuft (oder den Zündschlüssel im Cockpit festhalten).', keys: ['O halten'], check: (s) => s.plane.running },
      { text: 'Der Motor läuft. Löse die Parkbremse, wenn sie angezogen ist.', keys: ['.'], check: (s) => !s.plane.parkingBrake },
      { text: 'Geschafft! Der Kaltstart sitzt. Weiter geht es mit der nächsten Lektion: Rollen und Start.', keys: [], check: () => true, hold: 3 },
    ],
  },
  {
    id: 'l-takeoff', title: '2 · Start und Steigflug', minutes: 5,
    desc: 'Vollgas, Mittellinie halten, bei 55 Knoten abheben, steigen und das Fahrwerk einfahren.',
    scenario: { start: { type: 'runway', airport: 'EDFE', runway: '26' }, tod: 10, weather: 'few' },
    steps: [
      { text: 'Du stehst auf der Bahn 26 in Egelsbach. Löse die Parkbremse, falls sie angezogen ist.', keys: ['.'], check: (s) => !s.plane.parkingBrake },
      { text: 'Gib Vollgas: Shift gedrückt halten, bis der Gashebel ganz vorn ist.', keys: ['Shift'], check: (s) => s.plane.throttle > 0.95 },
      { text: 'Halte die Mittellinie mit dem Seitenruder. Die Fahrt baut sich auf …', keys: ['Q', 'E'], check: (s) => s.ias > 50 },
      { text: 'Rotieren: bei 55 kt die Nase sanft anheben (S), bis die Cessna abhebt.', keys: ['S'], check: (s) => !s.plane.onGround && s.agl > 10 },
      { text: 'Gut! Halte etwa 75 kt und steige auf 500 ft über Grund.', keys: ['W', 'S'], check: (s) => s.agl > 500 * FT },
      { text: 'Fahrwerk einfahren.', keys: ['L'], check: (s) => !s.plane.gearDown },
      { text: 'Steige weiter auf 1500 ft über Grund, Flügel waagerecht.', keys: ['W', 'S', 'A', 'D'], check: (s) => s.agl > 1500 * FT && Math.abs(s.bank) < 10 },
      { text: 'Sauberer Start! Nächste Lektion: Kurven und Trimmen.', keys: [], check: () => true, hold: 3 },
    ],
  },
  {
    id: 'l-turns', title: '3 · Kurven, Höhe und Trimmung', minutes: 6,
    desc: 'Geradeaus die Höhe halten, Kurven mit 20 bis 30 Grad Querneigung fliegen und das Flugzeug austrimmen.',
    scenario: { start: { type: 'air', lat: 49.98, lon: 8.55, alt_ft: 3000, heading: 260 }, tod: 11, weather: 'few' },
    steps: [
      { text: 'Du fliegst in 3000 ft über Grund. Halte 15 Sekunden lang die Höhe: Variometer nahe null.', keys: ['W', 'S'], hold: 15, check: (s) => Math.abs(s.vs) < 300 && Math.abs(s.bank) < 15 },
      {
        text: 'Linkskurve: Querneigung etwa 25° (A), leicht ziehen, um die Höhe zu halten. Fliege auf Kurs {target}°.', keys: ['A', 'S'],
        start: (s, st) => (st.target = Math.round(((s.hdg - 90 + 360) % 360) / 10) * 10 || 360),
        check: (s, st) => Math.abs(angDiff(s.hdg, st.target)) < 10 && Math.abs(s.bank) < 10,
      },
      {
        text: 'Rechtskurve zurück auf Kurs {target}°.', keys: ['D', 'S'],
        start: (s, st) => (st.target = Math.round(((s.hdg + 90) % 360) / 10) * 10 || 360),
        check: (s, st) => Math.abs(angDiff(s.hdg, st.target)) < 10 && Math.abs(s.bank) < 10,
      },
      { text: 'Trimmen: Pos1/Ende (oder Num 7/1), bis die Cessna ohne Ziehen oder Drücken geradeaus fliegt. Halte 10 Sekunden ohne W/S die Höhe.', keys: ['Pos1', 'Ende'], hold: 10, check: (s) => Math.abs(s.vs) < 250 && !s.pitchInput },
      { text: 'Gas auf etwa 60 % zurück und weiter die Höhe halten.', keys: ['Strg'], check: (s) => s.plane.throttle < 0.65 && Math.abs(s.vs) < 300 },
      { text: 'Sehr gut! Nächste Lektion: Anflug und Landung.', keys: [], check: () => true, hold: 3 },
    ],
  },
  {
    id: 'l-landing', title: '4 · Anflug und Landung', minutes: 5,
    desc: 'Im Endanflug auf Egelsbach: Gas raus, Klappen, Fahrwerk, Sinkrate halten, abfangen und ausrollen.',
    scenario: { start: { type: 'approach', airport: 'EDFE', runway: '26' }, tod: 10, weather: 'few' },
    steps: [
      { text: 'Du bist 8 km vor der Bahn 26. Nimm Gas zurück auf etwa 40 %.', keys: ['Strg'], check: (s) => s.plane.throttle < 0.45 },
      { text: 'Fahrwerk ausfahren! (Die RG hat ein Einziehfahrwerk.)', keys: ['L'], check: (s) => s.plane.gearDown && s.plane.gear > 0.99 },
      { text: 'Klappen setzen: zweimal F für 20°.', keys: ['F'], check: (s) => (s.plane.flapDeg ? s.plane.flapDeg() : s.plane.flaps * 30) >= 19 },
      { text: 'Halte etwa 65 kt und 400–600 ft/min Sinken. Die PAPI-Lichter links der Bahn: 2 weiß, 2 rot ist richtig.', keys: ['W', 'S', 'Shift', 'Strg'], check: (s) => s.agl < 200 * FT },
      { text: 'Kurz vor dem Aufsetzen: Gas ganz raus und die Nase sanft anheben (abfangen).', keys: ['Strg', 'S'], check: (s) => s.plane.onGround },
      { text: 'Aufgesetzt! Bremsen bis zum Stillstand.', keys: ['B'], check: (s) => s.plane.onGround && s.gs < 3 },
      { text: 'Glückwunsch, du hast die Flugschule abgeschlossen! Probier jetzt die Missionen.', keys: [], check: () => true, hold: 3 },
    ],
  },
];
  end;
  result := gLessons;
end;

{ TTutorialRunner }

constructor TTutorialRunner.Create(lesson: Variant);
begin
  l := lesson;
  i := 0;
  held := 0;
  st := NewObj;
  started := false;
  done := false;
  failed := '';
  flash := 0;
end;

function TTutorialRunner.step: Variant;
begin
  result := l.steps[i];
end;

function TTutorialRunner.text: String;
begin
  var s := step;
  var t: String := '';
  if Truthy(s) and Truthy(s.text) then t := JStr(s.text);
  var stv := st;
  asm
    @result = (@t).replace(/\{(\w+)\}/g, (m, k) => ((@stv)[k] !== undefined ? String((@stv)[k]).padStart(3, '0') : m));
  end;
end;

procedure TTutorialRunner.skip;
begin
  next;
end;

procedure TTutorialRunner.next;
begin
  i := i + 1;
  held := 0;
  st := NewObj;
  started := false;
  flash := 1.2;
  if i >= ArrLen(l.steps) then done := true;
end;

procedure TTutorialRunner.update(dt: Float; s: Variant);
begin
  if done or (failed <> '') then exit;
  if Truthy(s.crash) then
  begin
    failed := 'Absturz. R startet die Lektion neu.';
    exit;
  end;
  if flash > 0 then flash := flash - dt;
  var stp := step;
  if not started then
  begin
    if Truthy(stp.start) then stp.start(s, st);
    started := true;
  end;
  if Truthy(stp.check(s, st)) then
  begin
    held := held + dt;
    if held >= JNum(OrElse(stp.hold, 0)) then next;
  end
  else held := 0;
end;

function TTutorialRunner.progress: Float;
begin
  var s := step;
  var h: Float := 0;
  if Truthy(s) and Truthy(s.hold) then h := JNum(s.hold);
  if h <> 0 then result := Min(held / h, 1) else result := 0;
end;

// ---------------------------------------------------------------- lessons done
function lessonsDone: Variant;
begin
  asm
    try {
      @result = JSON.parse(localStorage.getItem('sw-lessons') || '{}') || {};
    } catch (e) {
      @result = {};
    }
  end;
end;

procedure markDone(const id: String);
begin
  var d := lessonsDone;
  d[id] := DateNow;
  asm
    try {
      localStorage.setItem('sw-lessons', JSON.stringify(@d));
    } catch (e) {}
  end;
end;

// ---------------------------------------------------------------- the panel
function boolText(b: Boolean): String;
begin
  if b then result := 'true' else result := 'false';
end;

function esc(const s: String): String;
begin
  result := StrReplace(StrReplace(StrReplace(StrReplace(StrReplace(s, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;'), '''', '&#39;');
end;

constructor TTutorialPanel.Create(opts: Variant);
begin
  var e := JDoc.createElement('div');
  e.id := 'tut';
  e.hidden := true;
  e.innerHTML := '<small id="tut-title"></small><div class="tut-steps" id="tut-dots"></div><p id="tut-text"></p><div class="tut-keys" id="tut-keys"></div>'#10
    + '      <div class="tut-hold" id="tut-hold"><i></i></div>'#10
    + '      <div class="tut-btns"><button type="button" id="tut-skip">Schritt überspringen</button><button type="button" id="tut-next" hidden>Nächste Lektion</button><button type="button" id="tut-quit">Beenden</button></div>';
  JDoc.body.append(e);
  for var ev in ['pointerdown', 'mousedown', 'wheel'] do
    e.addEventListener(ev, procedure (x: Variant) begin x.stopPropagation(); end);
  var onSkip := opts.onSkip; var onQuit := opts.onQuit; var onNext := opts.onNext;
  e.querySelector('#tut-skip').onclick := procedure begin CallFn(onSkip); end;
  e.querySelector('#tut-quit').onclick := procedure begin CallFn(onQuit); end;
  e.querySelector('#tut-next').onclick := procedure begin CallFn(onNext); end;
  el := e;
  lastKey := '';
end;

procedure TTutorialPanel.show(&on: Boolean);
begin
  el.hidden := not &on;
end;

procedure TTutorialPanel.render(r: TTutorialRunner; hasNext: Boolean);
begin
  var e := el;
  var q := lambda (id: String): Variant => e.querySelector(id);
  q('#tut-title').textContent := 'Flugschule · ' + JStr(r.l.title);
  var dots := '';
  for var i := 0 to ArrLen(r.l.steps) - 1 do
  begin
    var c := '';
    if i < r.i then c := 'ok' else if i = r.i then c := 'on';
    dots := dots + '<i class="' + c + '"></i>';
  end;
  q('#tut-dots').innerHTML := dots;
  // (JS template: null prints as "null")
  var fs := 'null';
  if r.failed <> '' then fs := r.failed;
  var key := IntToStr(r.i) + '|' + boolText(r.done) + '|' + fs + '|' + r.text;
  if key <> lastKey then
  begin
    lastKey := key;
    var tx: String;
    if r.failed <> '' then tx := r.failed
    else if r.done then tx := JStr(r.l.steps[ArrLen(r.l.steps) - 1].text)
    else tx := r.text;
    q('#tut-text').textContent := tx;
    var kh := '';
    if not (r.done or (r.failed <> '')) then
    begin
      var ks := r.step.keys;
      for var i := 0 to ArrLen(ks) - 1 do kh := kh + '<kbd>' + esc(JStr(ks[i])) + '</kbd>';
    end;
    q('#tut-keys').innerHTML := kh;
    q('#tut-skip').hidden := r.done or (r.failed <> '');
    q('#tut-next').hidden := not (r.done and hasNext);
  end;
  var p := r.progress;
  if p > 0 then q('#tut-hold').style.visibility := 'visible' else q('#tut-hold').style.visibility := 'hidden';
  q('#tut-hold i').style.width := JStr(p * 100) + '%';
  el.classList.toggle('flash', r.flash > 0);
end;

end.
