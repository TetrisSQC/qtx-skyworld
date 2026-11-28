unit sw.atc;

// 1:1 port of NativeJS/src/atc.js
// Optional air traffic control in flight (from the atc.html demo): the
// controllers talk to you as the flight goes on (start-up, take-off,
// departure, approach, landing, taxi, and when you stray from an assignedFt
// altitude), and you pick the right readback out of three. Phrases are
// built from the real airport, runway, wind and QNH; frequencies are made up
// (the airport data has none). English phraseology, spoken by the browser's
// speech synthesis if wanted. TAtcSession is the logic, TAtcPanel the panel.
//
// Port notes: regular expressions are built with RegExp from Pascal strings
// (a `$` inside an asm block breaks its parser). The session's `current`,
// `log` and `stats` are JS objects (the panel shows them); its options `o`
// are a JS object {callsign, airports, runwayStarts (a function), destination}.

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TAtcSession = class
  public
    o: Variant;
    cs: String;
    phase: String;
    current: Variant;
    log: Variant;
    stats: Variant;
    // altitude assignedFt (ft), or null
    assignedFt: Variant;
    devT: Float;
    air: Float;
    rand: Integer;
    st: Variant;
    dep: Variant;
    dest: Variant;
    destRwy: String;
    lastApt: Variant;
    // called with each new instruction (JS function or null)
    onSay: Variant;
    constructor Create(ao: Variant);
    // start: { apt, rwy (start name), onGround, cold, approach, free }, sample
    procedure begin_(ast, s: Variant);
    // a pseudo random 0..1 (steady per session)
    function rnd: Float;
    function wind(s: Variant): String;
    function where(s, a: Variant): String;
    function nearest(s: Variant; nm: Float): Variant; overload;
    function nearest(s: Variant; nm: Float; predFn: Variant): Variant; overload;
    procedure say(const service: String; apt: Variant; const text: String; parts: Variant; const explain: String);
    function readback(parts: Variant): String;
    function wrong(part: Variant): Variant;
    procedure takeoff(s: Variant);
    procedure landing(s: Variant);
    // the player picked readback i: true if right (null without an instruction)
    function answer(i: Integer): Variant;
    // s: { lat, lon, agl, altFt, onGround, gs (kt), vs, running, qnh, wind: {from, kt} }
    procedure update(dt: Float; s: Variant);
  end;

  TAtcPanel = class
  public
    el: Variant;
    voice: Boolean;
    open: Boolean;
    session: TAtcSession;
    voiceName: Variant;
    lastExplain: String;
    constructor Create;
    procedure attach(asession: TAtcSession);
    procedure show(&on: Boolean);
    procedure speak(text: Variant; force: Boolean = false);
    procedure pick(i: Integer);
    procedure render(keepFb: Boolean = false);
  end;

function atcDistM(lat1, lon1, lat2, lon2: Float): Float;
// a made-up but steady frequency per airport and service (the data has none)
function freq(const ident, service: String): String;
// the runway (from runwayStarts) most into the wind
function runwayIntoWind(starts: Variant; windFrom: Float): Variant;
// the spoken form: callsign letters in the alphabet, runway / frequency / QNH digit by digit
function speakable(const text: String): String;
// A score for how good a voice is for the tower (higher is better; -1 unusable).
function voiceScore(v: Variant): Float;
// English voices, best first.
function rankVoices(voices: Variant): Variant;
// The voice named (if there), else the best one.
function pickVoice(voices: Variant; name: Variant): Variant;

implementation

function FT: Float; begin result := 0.3048; end;
function RE: Float; begin result := 6371008.8; end;
function rad(d: Float): Float; begin result := (d * PI) / 180; end;
function deg(r: Float): Float; begin result := (r * 180) / PI; end;

function rx(const pattern, flags: String): Variant;
begin
  asm @result = new RegExp(@pattern, @flags); end;
end;

function atcDistM(lat1, lon1, lat2, lon2: Float): Float;
begin
  var p1 := rad(lat1); var p2 := rad(lat2);
  var a := Pow(Sin((p2 - p1) / 2), 2) + Cos(p1) * Cos(p2) * Pow(Sin(rad(lon2 - lon1) / 2), 2);
  result := 2 * RE * ArcSin(Min(1, Sqrt(a)));
end;

function atcBearing(lat1, lon1, lat2, lon2: Float): Float;
begin
  var p1 := rad(lat1); var p2 := rad(lat2); var dl := rad(lon2 - lon1);
  result := FMod(deg(ArcTan2(Sin(dl) * Cos(p2), Cos(p1) * Sin(p2) - Sin(p1) * Cos(p2) * Cos(dl))) + 360, 360);
end;

function freq(const ident, service: String): String;
begin
  var h := ToU32(2166136261);
  var key := ident + '/' + service;
  var cps: Variant;
  asm @cps = [...@key].map((c) => c.charCodeAt(0)); end;
  for var i := 0 to ArrLen(cps) - 1 do h := ToU32(Imul(h xor Integer(cps[i]), 16777619));
  var b0, b1: Float;
  if service = 'ground' then begin b0 := 121.6; b1 := 121.975; end
  else if service = 'tower' then begin b0 := 118.0; b1 := 119.975; end
  else begin b0 := 119.0; b1 := 127.975; end;
  var steps := MathRound((b1 - b0) / 0.025);
  result := Fixed(b0 + FMod(h, steps) * 0.025, 3);
end;

function runwayIntoWind(starts: Variant; windFrom: Float): Variant;
begin
  result := JNull;
  var bw := -Inf;
  for var i := 0 to ArrLen(starts) - 1 do
  begin
    var s := starts[i];
    var hdg := atcBearing(JNum(s.from[0]), JNum(s.from[1]), JNum(s.&to[0]), JNum(s.&to[1]));
    var head := Cos(rad(windFrom - hdg));
    var pk: Float := 0;
    if Truthy(s.rwy.paved) then pk := 0.3;
    var w := head + pk + Min(JNum(s.rwy.len) / 3000, 1) * 0.3;
    if w > bw then
    begin
      bw := w;
      result := s;
    end;
  end;
end;

var
  FNato, FDig: Variant;

function NATO: Variant;
begin
  if IsUndef(FNato) then
    asm
      @FNato = { A: 'alpha', B: 'bravo', C: 'charlie', D: 'delta', E: 'echo', F: 'foxtrot', G: 'golf', H: 'hotel', I: 'india', J: 'juliett', K: 'kilo', L: 'lima', M: 'mike', N: 'november', O: 'oscar', P: 'papa', Q: 'quebec', R: 'romeo', S: 'sierra', T: 'tango', U: 'uniform', V: 'victor', W: 'whiskey', X: 'x-ray', Y: 'yankee', Z: 'zulu' };
    end;
  result := FNato;
end;

function DIG: Variant;
begin
  if IsUndef(FDig) then FDig := Arr(['zero', 'one', 'two', 'tree', 'four', 'fife', 'six', 'seven', 'eight', 'niner']);
  result := FDig;
end;

// the digits of a string, spoken one by one
function digits(const n: String): String;
begin
  var dg := DIG;
  var parts: TStrArray := [];
  for var i := 1 to n.Length do parts.Add(JStr(dg[Ord(n[i]) - 48]));
  result := parts.Join(' ');
end;

function speakable(const text: String): String;
begin
  var t := Variant(text);
  var nato := NATO;
  t := t.replace(rx('\b([A-Z])-([A-Z]{4})\b', 'g'), function (m, a, b: Variant): Variant
    begin
      var w: TStrArray := [JStr(nato[a])];
      var bs := JStr(b);
      for var i := 1 to bs.Length do w.Add(JStr(nato[bs[i]]));
      result := w.Join(' ');
    end);
  t := t.replace(rx('runway (\d{1,2})([LCR]?)', 'gi'), function (m, n, s: Variant): Variant
    begin
      var r := 'runway ' + digits(JStr(n));
      var ss := JStr(s);
      if ss <> '' then
      begin
        var u: String := Variant(ss).toUpperCase();
        if u = 'L' then r := r + ' left' else if u = 'C' then r := r + ' center' else if u = 'R' then r := r + ' right';
      end;
      result := r;
    end);
  t := t.replace(rx('(\d{3})\.(\d{1,3})', 'g'), function (m, a, b: Variant): Variant
    begin
      var bb: String := b.replace(rx('0+$', ''), '');
      if bb = '' then bb := '0';
      result := digits(JStr(a)) + ' decimal ' + digits(bb);
    end);
  t := t.replace(rx('QNH (\d{3,4})', 'g'), function (m, n: Variant): Variant
    begin
      result := 'QNH ' + digits(JStr(n));
    end);
  t := t.replace(rx('heading (\d{3})', 'g'), function (m, n: Variant): Variant
    begin
      result := 'heading ' + digits(JStr(n));
    end);
  t := t.replace(rx('(\d+) degrees (\d+) knots', 'g'), function (m, a, b: Variant): Variant
    begin
      result := digits(PadStart(JStr(a), 3, '0')) + ' degrees ' + JStr(b) + ' knots';
    end);
  result := JStr(t);
end;

function rwyName(s: Variant): String;
begin
  if Truthy(s) then result := JStr(OrElse(s.name, '')) else result := '';
end;

function alt100(ft: Float): Float;
begin
  result := Max(1500, MathRound(ft / 500) * 500);
end;

function part(k, v: Variant): Variant;
begin
  result := Arr([k, v]);
end;

{ TAtcSession }

constructor TAtcSession.Create(ao: Variant);
begin
  o := ao;
  cs := JStr(OrElse(ao.callsign, 'D-EXYZ'));
  phase := 'idle';
  current := JNull;
  log := NewArr;
  stats := NewObj;
  stats.asked := 0;
  stats.right := 0;
  assignedFt := JNull;
  devT := 0;
  air := 0;
  rand := 1;
  dep := JNull;
  dest := JNull;
  destRwy := '';
  lastApt := JNull;
  onSay := JNull;
end;

function stripAirport(const name: String): String;
begin
  result := Variant(name).replace(rx(' (International )?Airport$', 'i'), '');
end;

procedure TAtcSession.begin_(ast, s: Variant);
begin
  st := ast;
  if Truthy(ast.apt) and Truthy(ast.apt.free) then dep := JNull else dep := Coalesce(ast.apt, JNull);
  dest := JNull;
  if Truthy(o.destination) then
  begin
    for var i := 0 to ArrLen(o.airports) - 1 do
      if SameValue(o.airports[i].ident, o.destination) then begin dest := o.airports[i]; break; end;
  end;
  log := NewArr;
  current := JNull;
  stats := NewObj;
  stats.asked := 0;
  stats.right := 0;
  assignedFt := JNull;
  air := 0;
  var la := MathRound(JNum(s.lat) * 1e4); var lo := MathRound(JNum(s.lon) * 1e4);
  var r: Integer;
  asm @r = ((@la) ^ (@lo)) >>> 0 || 1; end;
  rand := r;
  var qnh := JStr(s.qnh);
  if Truthy(ast.approach) and Truthy(dep) then
  begin
    if not Truthy(dest) then dest := dep;
    phase := 'approach_sent';
    landing(s);
  end else if Truthy(ast.free) or not Truthy(ast.onGround) then
  begin
    phase := 'enroute';
    var nr := nearest(s, 40);
    if Truthy(nr) then
      say('approach', nr, cs + ', ' + stripAirport(JStr(nr.name)) + ' Approach, radar contact, ' + where(s, nr) + ', maintain VFR, QNH ' + qnh + '.',
        Arr([part('radar contact', JNull), part('QNH', s.qnh)]), 'Radarkontakt bestätigt und QNH zurückgelesen.');
    assignedFt := JNull;
  end else if Truthy(ast.cold) or not Truthy(s.running) then
  begin
    phase := 'startup';
    var rw := JStr(ast.rwy);
    say('ground', dep, cs + ', ' + JStr(dep.ident) + ' Ground, start-up approved, runway ' + rw + ', QNH ' + qnh + ', report ready for departure.',
      Arr([part('clause', 'start-up approved'), part('runway', ast.rwy), part('QNH', s.qnh)]), 'Anlassen genehmigt: Bahn und QNH gehören in den Readback.');
  end else
  begin
    phase := 'lineup';
    takeoff(s);
  end;
end;

function TAtcSession.rnd: Float;
begin
  rand := ToU32(Imul(rand, 1664525) + 1013904223);
  result := rand / 4294967296;
end;

function TAtcSession.wind(s: Variant): String;
begin
  var d := MathRound(JNum(s.wind.from) / 10) * 10;
  if d = 0 then d := 360;
  if JNum(s.wind.kt) < 3 then result := 'wind calm'
  else result := 'wind ' + PadStart(JStr(d), 3, '0') + ' degrees ' + JStr(MathRound(JNum(s.wind.kt))) + ' knots';
end;

function TAtcSession.where(s, a: Variant): String;
begin
  var d := atcDistM(JNum(s.lat), JNum(s.lon), JNum(a.lat), JNum(a.lon)) / 1852;
  var b := atcBearing(JNum(a.lat), JNum(a.lon), JNum(s.lat), JNum(s.lon));
  var dirs: TStrArray := ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];
  var dir := dirs[Round(FMod(MathRound(b / 45), 8))];
  result := JStr(Max(1, MathRound(d))) + ' miles ' + dir + ' of ' + JStr(a.ident);
end;

function TAtcSession.nearest(s: Variant; nm: Float): Variant;
begin
  result := nearest(s, nm, JNull);
end;

function TAtcSession.nearest(s: Variant; nm: Float; predFn: Variant): Variant;
begin
  result := JNull;
  var bd := nm * 1852;
  var aps := o.airports;
  var slat := JNum(s.lat); var slon := JNum(s.lon);
  for var i := 0 to ArrLen(aps) - 1 do
  begin
    var a := aps[i];
    if JNum(a.kind) < 1 then continue;
    var anyR := false;
    for var k := 0 to ArrLen(a.rwys) - 1 do
      if Truthy(a.rwys[k].paved) and Truthy(a.rwys[k].pos[0]) then begin anyR := true; break; end;
    if not anyR then continue;
    if Abs(JNum(a.lat) - slat) > 1 then continue;
    if Truthy(predFn) and not Truthy(CallFn(predFn, a)) then continue;
    var d := atcDistM(slat, slon, JNum(a.lat), JNum(a.lon));
    if d < bd then
    begin
      bd := d;
      result := a;
    end;
  end;
end;

procedure TAtcSession.say(const service: String; apt: Variant; const text: String; parts: Variant; const explain: String);
begin
  var sv := 'Approach';
  if service = 'ground' then sv := 'Ground' else if service = 'tower' then sv := 'Tower' else if service = 'departure' then sv := 'Departure';
  var station := JStr(apt.ident) + ' ' + sv;
  var right := readback(parts);
  var wrongs: TStrArray := [];
  var mutable: TIntArray := [];
  for var i := 0 to ArrLen(parts) - 1 do if not IsUndef(parts[i][1]) then mutable.Add(i);
  var k := 0;
  while (k < 8) and (wrongs.Length < 2) do
  begin
    var i := mutable[Floor(rnd * mutable.Length)];
    var alt := NewArr;
    for var q := 0 to ArrLen(parts) - 1 do alt.push(parts[q].slice());
    alt[i][1] := wrong(parts[i]);
    var w := readback(alt);
    if (w <> right) and (wrongs.IndexOf(w) < 0) then wrongs.Add(w);
    k := k + 1;
  end;
  var choices: TStrArray := [right];
  for var w in wrongs do choices.Add(w);
  // shuffle, remember where the right one went
  var keyed := NewArr;
  for var i := 0 to choices.Length - 1 do keyed.push(Arr([rnd, i]));
  keyed.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
  var order: TIntArray := [];
  for var i := 0 to ArrLen(keyed) - 1 do order.Add(Round(JNum(keyed[i][1])));
  var c := NewObj;
  c.station := station;
  c.freq := freq(JStr(apt.ident), service);
  c.text := text;
  var ch := NewArr;
  for var i in order do ch.push(choices[i]);
  c.choices := ch;
  c.correct := order.IndexOf(0);
  c.explain := explain;
  c.tries := 0;
  current := c;
  stats.asked := JNum(stats.asked) + 1;
  var l := NewObj;
  l.who := station;
  l.text := text;
  log.unshift(l);
  if Truthy(onSay) then CallFn(onSay, current);
end;

function TAtcSession.readback(parts: Variant): String;
begin
  var words: TStrArray := [];
  for var i := 0 to ArrLen(parts) - 1 do
  begin
    var k := JStr(parts[i][0]); var v := parts[i][1];
    if IsNullish(v) and not IsUndef(v) then words.Add(k)
    else if k = 'runway' then words.Add('runway ' + JStr(v))
    else if k = 'QNH' then words.Add('QNH ' + JStr(v))
    else if k = 'altitude' then words.Add('altitude ' + JStr(v) + ' feet')
    else if k = 'climb' then words.Add('climb altitude ' + JStr(v) + ' feet')
    else if k = 'descend' then words.Add('descend altitude ' + JStr(v) + ' feet')
    else if k = 'contact' then words.Add(JStr(v))
    else if k = 'heading' then words.Add('heading ' + JStr(v))
    else words.Add(JStr(v));
  end;
  result := words.Join(', ') + ', ' + cs + '.';
end;

function TAtcSession.wrong(part: Variant): Variant;
begin
  var k := JStr(part[0]); var v := part[1];
  if IsNullish(v) and not IsUndef(v) then exit(k);
  if k = 'runway' then
  begin
    var m := rx('^(\d+)([LCR]?)$', '').exec(v);
    if not Truthy(m) then exit(v);
    var opp := FMod(JNum(m[1]) + 17, 36) + 1;
    var ls := JStr(m[2]);
    var side := '';
    if ls = 'L' then side := 'R' else if ls = 'R' then side := 'L' else if ls = 'C' then side := 'L';
    var side2 := '';
    if ls = 'L' then side2 := 'R' else if ls = 'R' then side2 := 'L' else if ls = 'C' then side2 := 'C';
    if (rnd < 0.5) and (ls <> '') then exit(JStr(m[1]) + side);
    exit(PadStart(JStr(opp), 2, '0') + side2);
  end;
  if k = 'QNH' then
  begin
    var dq: Float := 10;
    if rnd < 0.5 then dq := -10;
    exit(JStr(JNum(v) + dq));
  end;
  if (k = 'altitude') or (k = 'climb') or (k = 'descend') then
  begin
    var da: Float := 1000;
    if rnd < 0.5 then da := -1000;
    exit(JStr(JNum(v) + da));
  end;
  if k = 'contact' then
    exit(v.replace(rx('(\d{3})\.(\d)(\d*)', ''), function (m, a, b, c: Variant): Variant
      begin
        result := JStr(a) + '.' + JStr(FMod(JNum(b) + 3, 10)) + JStr(c);
      end));
  var sv := JStr(v);
  if sv = 'cleared for take-off' then exit('line up and wait');
  if sv = 'cleared to land' then exit('continue approach');
  if sv = 'start-up approved' then exit('start-up not approved');
  if sv = 'hold short of all runways' then exit('cross all runways');
  result := v;
end;

procedure TAtcSession.takeoff(s: Variant);
begin
  var a := dep;
  var rw := JStr(st.rwy);
  say('tower', a, cs + ', ' + JStr(a.ident) + ' Tower, runway ' + rw + ', ' + wind(s) + ', cleared for take-off.',
    Arr([part('runway', st.rwy), part('clearance', 'cleared for take-off')]), 'Startfreigabe: Bahn und „cleared for take-off“ zurücklesen.');
  phase := 'takeoff_sent';
end;

procedure TAtcSession.landing(s: Variant);
begin
  var a := dest;
  var sr := runwayIntoWind(CallFn(o.runwayStarts, a), JNum(s.wind.from));
  if Truthy(st.approach) and SameValue(a, dep) then destRwy := JStr(st.rwy) else destRwy := rwyName(sr);
  say('tower', a, cs + ', ' + JStr(a.ident) + ' Tower, runway ' + destRwy + ', ' + wind(s) + ', cleared to land.',
    Arr([part('runway', destRwy), part('clearance', 'cleared to land')]), 'Landefreigabe: Bahn und „cleared to land“ zurücklesen.');
  phase := 'landing_sent';
end;

function TAtcSession.answer(i: Integer): Variant;
begin
  var c := current;
  if not Truthy(c) then exit(JNull);
  c.tries := JNum(c.tries) + 1;
  var ok := i = JNum(c.correct);
  var l := NewObj;
  l.who := 'Pilot';
  l.text := c.choices[i];
  l.ok := ok;
  log.unshift(l);
  if ok then
  begin
    if JNum(c.tries) = 1 then stats.right := JNum(stats.right) + 1;
    current := JNull;
  end;
  result := ok;
end;

procedure TAtcSession.update(dt: Float; s: Variant);
begin
  if phase = 'idle' then exit;
  var onGround := Truthy(s.onGround);
  if not onGround then air := air + dt;
  var qnh := JStr(s.qnh);
  // altitude watch once one is assignedFt
  if Truthy(assignedFt) and (not onGround) and not Truthy(current) then
  begin
    var off := JNum(s.altFt) - JNum(assignedFt);
    if Abs(off) > 300 then devT := devT + dt else devT := 0;
    if devT > 20 then
    begin
      devT := -40;
      var a := lastApt;
      if not Truthy(a) then a := dep;
      if not Truthy(a) then a := nearest(s, 60);
      if Truthy(a) then
      begin
        var hl := 'low'; var cl := 'climbing';
        if off > 0 then begin hl := 'high'; cl := 'descending'; end;
        say('approach', a, cs + ', check altitude, assigned altitude ' + JStr(assignedFt) + ' feet, you are ' + hl + '.',
          Arr([part('altitude', assignedFt), part(cl, JNull)]), 'Höhenabweichung: zugewiesene Höhe und Korrektur bestätigen.');
      end;
    end;
  end;
  if Truthy(current) then exit; // one at a time
  if phase = 'startup' then
  begin
    if Truthy(s.running) then
    begin
      phase := 'lineup';
      takeoff(s);
    end;
  end else if phase = 'takeoff_sent' then
  begin
    if (not onGround) and (JNum(s.agl) > 250) then
    begin
      var a := dep;
      var big := JNum(a.kind) = 2;
      var f := freq(JStr(a.ident), 'departure');
      if big then say('tower', a, cs + ', contact ' + JStr(a.ident) + ' Departure ' + f + ', goodbye.', Arr([part('contact', f)]), 'Frequenzwechsel: neue Frequenz zurücklesen.')
      else say('tower', a, cs + ', leaving the circuit, frequency change approved.', Arr([part('frequency change approved', JNull)]), 'Frequenzwechsel genehmigt.');
      if big then phase := 'handoff' else phase := 'enroute';
    end;
  end else if phase = 'handoff' then
  begin
    var a := dep;
    assignedFt := alt100(JNum(a.elev) / FT + 3000);
    lastApt := a;
    say('departure', a, cs + ', ' + JStr(a.ident) + ' Departure, radar contact, climb altitude ' + JStr(assignedFt) + ' feet, QNH ' + qnh + '.',
      Arr([part('climb', assignedFt), part('QNH', s.qnh)]), 'Steigflug: Höhe und QNH zurücklesen.');
    phase := 'enroute';
  end else if phase = 'enroute' then
  begin
    // the destination: the mission's airport, else the nearest field once on the way down
    if air < 90 then exit;
    var d := dest;
    if not Truthy(d) then
    begin
      if (JNum(s.vs) < -1) and (JNum(s.agl) < 1500) then
      begin
        var me := Self;
        var predFn: Variant;
        var pf := function (a: Variant): Boolean begin result := (not SameValue(a, me.dep)) or (me.air > 600); end;
        asm @predFn = @pf; end;
        d := nearest(s, 15, predFn);
      end else d := JNull;
    end;
    if not Truthy(d) then exit;
    var dist := atcDistM(JNum(s.lat), JNum(s.lon), JNum(d.lat), JNum(d.lon)) / 1852;
    if dist > 15 then exit;
    dest := d;
    lastApt := d;
    var sr := runwayIntoWind(CallFn(o.runwayStarts, d), JNum(s.wind.from));
    destRwy := rwyName(sr);
    assignedFt := alt100(JNum(d.elev) / FT + 2000);
    say('approach', d, cs + ', ' + JStr(d.ident) + ' Approach, ' + where(s, d) + ', descend altitude ' + JStr(assignedFt) + ' feet, QNH ' + qnh + ', expect visual approach runway ' + destRwy + '.',
      Arr([part('descend', assignedFt), part('QNH', s.qnh), part('runway', destRwy)]), 'Sinkflug: Höhe, QNH und erwartete Bahn zurücklesen.');
    phase := 'approach_sent';
  end else if phase = 'approach_sent' then
  begin
    var d := dest;
    if atcDistM(JNum(s.lat), JNum(s.lon), JNum(d.lat), JNum(d.lon)) / 1852 < 6 then
    begin
      assignedFt := JNull;
      landing(s);
    end;
  end else if phase = 'landing_sent' then
  begin
    var d := dest;
    if onGround and (JNum(s.gs) < 35) and (atcDistM(JNum(s.lat), JNum(s.lon), JNum(d.lat), JNum(d.lon)) < 5000) then
    begin
      var f := freq(JStr(d.ident), 'ground');
      say('tower', d, cs + ', vacate runway when able, contact Ground ' + f + '.', Arr([part('vacate runway', JNull), part('contact', f)]), 'Bahn verlassen und Frequenzwechsel zurücklesen.');
      phase := 'vacate_sent';
    end;
  end else if phase = 'vacate_sent' then
  begin
    var d := dest;
    say('ground', d, cs + ', ' + JStr(d.ident) + ' Ground, taxi to the apron, hold short of all runways.', Arr([part('taxi to the apron', JNull), part('clause', 'hold short of all runways')]), '„Hold short“ muss immer zurückgelesen werden.');
    phase := 'done';
  end;
end;

// ---------------------------------------------------------------- the panel

function esc(s: Variant): String;
begin
  result := Variant(JStr(s)).replace(rx('[&<>"'']', 'g'), function (c: Variant): Variant
    begin
      var ch := JStr(c);
      if ch = '&' then result := '&amp;'
      else if ch = '<' then result := '&lt;'
      else if ch = '>' then result := '&gt;'
      else if ch = '"' then result := '&quot;'
      else result := '&#39;';
    end);
end;

constructor TAtcPanel.Create;
begin
  var e := JDoc.createElement('div');
  e.id := 'atc';
  e.hidden := true;
  e.innerHTML := #10 +
    '      <div class="atc-head"><span class="atc-dot"></span><b id="atc-station">ATC</b><span id="atc-freq"></span><span class="atc-score" id="atc-score"></span>' + #10 +
    '        <button type="button" id="atc-say" title="Wiederholen">↻</button><button type="button" id="atc-close" title="Schließen (T)">×</button></div>' + #10 +
    '      <p class="atc-msg" id="atc-msg"></p>' + #10 +
    '      <div class="atc-choices" id="atc-choices"></div>' + #10 +
    '      <p class="atc-fb" id="atc-fb"></p>' + #10 +
    '      <details class="atc-log"><summary>Funkprotokoll</summary><div id="atc-log"></div></details>';
  JDoc.body.append(e);
  el := e;
  voice := true;
  open := false;
  session := nil;
  voiceName := JNull;
  lastExplain := '';
  // clicks here must not reach the cockpit or turn the view
  var stop := procedure (ev: Variant) begin ev.stopPropagation(); end;
  var stopV: Variant;
  asm @stopV = @stop; end;
  for var ev in ['pointerdown', 'mousedown', 'wheel'] do e.addEventListener(ev, stopV);
  var me := Self;
  var onClose := procedure begin me.show(false); end;
  var onSayBtn := procedure
    begin
      var s := me.session;
      if (s = nil) or (ArrLen(s.log) = 0) then exit;
      var txt: Variant := JNull;
      if Truthy(s.current) then txt := s.current.text;
      if not Truthy(txt) then
        for var i := 0 to ArrLen(s.log) - 1 do
          if JStr(s.log[i].who) <> 'Pilot' then begin txt := s.log[i].text; break; end;
      me.speak(txt);
    end;
  var onKey := procedure (ke: Variant)
    begin
      if me.session = nil then exit;
      if Truthy(ke.target.closest) and Truthy(ke.target.closest('input, textarea, select')) then exit;
      if (JStr(ke.code) = 'KeyT') and not Truthy(ke.&repeat) then
      begin
        me.show(not me.open);
        ke.preventDefault();
      end;
      var k := -1;
      var code := JStr(ke.code);
      if code = 'Digit2' then k := 0 else if code = 'Digit3' then k := 1 else if code = 'Digit4' then k := 2;
      if (k >= 0) and me.open and Truthy(me.session.current) then
      begin
        me.pick(k);
        ke.preventDefault();
      end;
    end;
  asm
    (@e).querySelector('#atc-close').onclick = @onClose;
    (@e).querySelector('#atc-say').onclick = @onSayBtn;
    window.addEventListener('keydown', @onKey);
  end;
end;

procedure TAtcPanel.attach(asession: TAtcSession);
begin
  session := asession;
  if asession = nil then
  begin
    show(false);
    asm window.speechSynthesis?.cancel(); end;
    exit;
  end;
  var me := Self;
  var cb := procedure (c: Variant)
    begin
      me.show(true);
      me.render;
      me.speak(c.text);
    end;
  var cbv: Variant;
  asm @cbv = @cb; end;
  asession.onSay := cbv;
  render;
end;

procedure TAtcPanel.show(&on: Boolean);
begin
  open := &on and (session <> nil);
  el.hidden := not open;
end;

procedure TAtcPanel.speak(text: Variant; force: Boolean = false);
begin
  var has: Boolean;
  asm @has = 'speechSynthesis' in window; end;
  if ((not voice) and not force) or (not Truthy(text)) or not has then exit;
  var spoken := speakable(JStr(text));
  var vn := voiceName;
  asm
    const ss = window.speechSynthesis;
    ss.cancel();
    const u = new SpeechSynthesisUtterance(@spoken);
    const v = @pickVoice(ss.getVoices(), @vn);
    u.lang = (v && v.lang) || 'en-US';
    if (v) u.voice = v;
    // controllers talk briskly
    u.rate = 1.08;
    u.pitch = 1.0;
    ss.speak(u);
  end;
end;

procedure TAtcPanel.pick(i: Integer);
begin
  var s := session;
  var ok := s.answer(i);
  var fb := el.querySelector('#atc-fb');
  if SameValue(ok, true) then
  begin
    fb.className := 'atc-fb good';
    fb.textContent := '✓ Richtig. ' + lastExplain;
  end else if SameValue(ok, false) then
  begin
    fb.className := 'atc-fb bad';
    fb.textContent := '✗ Falsch zurückgelesen: Lies die Anweisung noch einmal und versuch es erneut.';
    el.querySelectorAll('#atc-choices button')[i].disabled := true;
  end;
  if SameValue(ok, true) then render(true);
end;

procedure TAtcPanel.render(keepFb: Boolean = false);
begin
  var s := session;
  var c := s.current;
  var last: Variant := JNull;
  for var i := 0 to ArrLen(s.log) - 1 do
    if JStr(s.log[i].who) <> 'Pilot' then begin last := s.log[i]; break; end;
  var q := function (id: String): Variant begin result := el.querySelector(id); end;
  if Truthy(c) then q('#atc-station').textContent := c.station
  else if Truthy(last) then q('#atc-station').textContent := last.who
  else q('#atc-station').textContent := 'ATC';
  if Truthy(c) then q('#atc-freq').textContent := c.freq else q('#atc-freq').textContent := '';
  if Truthy(c) then q('#atc-msg').textContent := c.text
  else if Truthy(last) then q('#atc-msg').textContent := last.text
  else q('#atc-msg').textContent := 'Keine Meldung.';
  if JNum(s.stats.asked) > 0 then q('#atc-score').textContent := JStr(s.stats.right) + '/' + JStr(s.stats.asked)
  else q('#atc-score').textContent := '';
  var box := q('#atc-choices');
  box.innerHTML := '';
  if Truthy(c) then
  begin
    lastExplain := JStr(c.explain);
    var me := Self;
    for var i := 0 to ArrLen(c.choices) - 1 do
    begin
      var b := JDoc.createElement('button');
      b.&type := 'button';
      b.innerHTML := '<kbd>' + IntToStr(i + 2) + '</kbd><span>' + esc(c.choices[i]) + '</span>';
      var idx := i;
      var onc := procedure begin me.pick(idx); end;
      asm (@b).onclick = @onc; end;
      box.append(b);
    end;
  end;
  if not keepFb then
  begin
    q('#atc-fb').className := 'atc-fb';
    if Truthy(c) then q('#atc-fb').textContent := 'Wähle den richtigen Readback (Tasten 2–4).' else q('#atc-fb').textContent := '';
  end;
  var html := '';
  for var i := 0 to Min(ArrLen(s.log), 12) - 1 do
  begin
    var l := s.log[i];
    var cls := '';
    if SameValue(l.ok, false) then cls := 'bad';
    html := html + '<div class="' + cls + '"><b>' + esc(l.who) + ':</b> ' + esc(l.text) + '</div>';
  end;
  q('#atc-log').innerHTML := html;
end;

// ---------------------------------------------------------------- voices
// The browser's speech voices, best first for a controller.

function voiceScore(v: Variant): Float;
begin
  var lang := JStr(OrElse(v.lang, ''));
  var name := JStr(v.name);
  var novelty := rx('albert|bad news|bahh|bells|boing|bubbles|cellos|deranged|good news|hysterical|jester|organ|superstar|trinoids|whisper|wobble|zarvox|junior|ralph|fred|kathy|princess|eddy|flo|grandma|grandpa|reed|rocko|sandy|shelley', 'i');
  if (not Truthy(rx('^en([-_]|$)', 'i').test(lang))) or Truthy(novelty.test(name)) then exit(-1);
  var s: Float := 0;
  if Truthy(rx('premium', 'i').test(name)) then s := s + 60
  else if Truthy(rx('enhanced|neural|natural|online', 'i').test(name)) then s := s + 45;
  if Truthy(rx('google', 'i').test(name)) then s := s + 30;
  if Truthy(rx('siri', 'i').test(name)) then s := s + 25;
  if Truthy(rx('samantha|alex|daniel|ava|evan|zoe|nathan|serena|tom|karen|moira|aaron|nicky', 'i').test(name)) then s := s + 15;
  if Truthy(rx('^en[-_](US|GB)', 'i').test(JStr(v.lang))) then s := s + 8;
  if not Truthy(v.localService) then s := s + 5;
  result := s;
end;

function rankVoices(voices: Variant): Variant;
begin
  result := voices.filter(lambda (v: Variant): Boolean => voiceScore(v) >= 0);
  result.sort(function (a, b: Variant): Float
    begin
      result := voiceScore(b) - voiceScore(a);
      if result = 0 then result := JNum(a.name.localeCompare(b.name));
    end);
end;

function pickVoice(voices: Variant; name: Variant): Variant;
begin
  if Truthy(name) then
    for var i := 0 to ArrLen(voices) - 1 do
      if SameValue(voices[i].name, name) then exit(voices[i]);
  var r := rankVoices(voices);
  if ArrLen(r) > 0 then result := r[0] else result := JNull;
end;

end.
