unit sw.fg.yasim;

// 1:1 port of NativeJS/src/fg/yasim.js
// A reader for YASim aircraft files (port of src/yasim.rs), made into what
// the fit takes: a JSBSim aircraft (sw.fg.jsbsim) with a lift and drag polar,
// its mass, centre of gravity, inertia and landing gear, and its engines.
//
// YASim keeps no coefficient tables: it solves for the lift and drag that
// make the aircraft fly as its file says at an approach (speed, angle of
// attack, flaps) and a cruise (speed, altitude, power or glide). The polar
// here is solved the same way, as a whole (see yasim.rs for the reasoning).
//
// The file's frame: metres, x forward, y left, z up; masses in pounds, speeds
// in knots, altitudes in feet, power in hp, thrust in lbf. The airplane, its
// surfaces and conditions are JS objects as in the original.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.fg.xml, sw.fg.jsbsim, sw.aircraft.spec;

// Rust `density`: air density (kg/m³) at an altitude (ft), standard atmosphere
function density(altFt: Float): Float;
// Rust `Airplane::parse`. Throws when unreadable.
function parseYasim(xml: String): Variant;
// Rust `Airplane::polar`: { polar, area (m²), span (m), mac (m) }
function polarOf(a: Variant): Variant;
// Rust `Airplane::to_jsbsim`: as what the fit reads, a JSBSim aircraft.
function yasimToJsbsim(a: Variant; const name: String): Variant;

implementation

function LB: Float; begin result := 0.453592; end;
function FT: Float; begin result := 0.3048; end;
function KT: Float; begin result := 0.514444; end;
function GRAV: Float; begin result := 9.80665; end;
function D2R: Float; begin result := PI / 180; end;

function vecOfV(v: Variant): TVec; begin asm @result = @v; end; end;
function MaxFloatJS: Float; begin asm @result = Number.MAX_VALUE; end; end;

function clamp(x, lo, hi: Float): Float;
begin
  result := Min(Max(x, lo), hi);
end;

// Rust `num`: a finite numeric attribute, or null
function numA(n: TXml; const k: String): Variant;
begin
  var s := n.attrs[k];
  asm
    {
    @result = null;
    if ((@s) !== undefined) {
      const t = (@s).trim();
      if (t) {
        const v = Number(t);
        if (Number.isFinite(v)) @result = v;
      }
    }
    }
  end;
end;

function fA(n: TXml; const k: String; d: Float): Float;
begin
  var v := numA(n, k);
  if IsNullish(v) then result := d else result := JNum(v);
end;

function posA(n: TXml): TVec;
begin
  result := [fA(n, 'x', 0), fA(n, 'y', 0), fA(n, 'z', 0)];
end;

function boolAttr(n: TXml; const k: String): Boolean;
begin
  var s := JStr(Coalesce(n.attrs[k], '')).Trim.ToLower;
  result := (s = '1') or (s = 'true') or (s = 'yes');
end;

type
  TStringArray = array of String;
  TAxisFn = function(const a: String): Boolean;

// Rust `driven`: the controls its <control-input>s drive from an axis matching `axis`
function driven(n: TXml; axis: TAxisFn): TStringArray;
begin
  result := [];
  for var c in n.children do
    if (c.tag = 'control-input') and not IsUndef(c.attrs.axis) and axis(JStr(c.attrs.axis).Trim) and not IsUndef(c.attrs.control) then
      result.Add(JStr(c.attrs.control).Trim.ToUpper);
end;

function anyAxis(const a: String): Boolean; begin result := true; end;

function isFlapsAxis(const a: String): Boolean;
begin
  var v: Variant := a;
  result := Truthy(v.endsWith('/flaps')) or Truthy(v.endsWith('/flaps-cmd')) or Truthy(v.endsWith('flap-cmd-norm'));
end;

function hasStr(const list: TStringArray; const s: String): Boolean;
begin
  for var x in list do if x = s then exit(true);
  result := false;
end;

// ------------------------------------------------------------------ surfaces (Rust `Surface`)

function sides(s: Variant): Float; begin if Truthy(s.mirrored) then result := 2 else result := 1; end;
// one side's span, across the airflow and seen from above (m)
function semispan(s: Variant): Float; begin result := JNum(s.length) * Cos(JNum(s.sweep) * D2R) * Abs(Cos(JNum(s.dihedral) * D2R)); end;
// its own area, both sides
function surfArea(s: Variant): Float; begin result := (sides(s) * JNum(s.length) * Cos(JNum(s.sweep) * D2R) * JNum(s.chord) * (1 + JNum(s.taper))) / 2; end;
// with the part the fuselage hides between the roots, as wing areas are given
function refArea(s: Variant): Float;
begin
  result := sides(s) * ((semispan(s) * JNum(s.chord) * (1 + JNum(s.taper))) / 2 + Abs(JNum(s.at[1])) * JNum(s.chord));
end;
function surfSpan(s: Variant): Float; begin result := 2 * (Abs(JNum(s.at[1])) + semispan(s)); end;
// mean aerodynamic chord
function mac(s: Variant): Float;
begin
  var t := JNum(s.taper);
  result := ((RT(2) / 3) * JNum(s.chord) * (1 + t + t * t)) / Max(1 + t, 1e-6);
end;
// the share of its area between two fractions of its length
function share(s: Variant; st, e: Float): Float;
begin
  st := clamp(st, 0, 1);
  e := clamp(e, 0, 1);
  var k := 1 - JNum(s.taper);
  var int := lambda (x: Float): Float => x - (k * x * x) / 2;
  result := Max((int(e) - int(st)) / int(1), 0);
end;
// points along its mid-chord line with the share of its area each stands for: [[p, w]]
function stations(s: Variant): Variant;
begin
  var sw := JNum(s.sweep) * D2R; var dh := JNum(s.dihedral) * D2R;
  var n := 4;
  result := NewArr;
  var at := vecOfV(s.at);
  var chord := JNum(s.chord); var taper := JNum(s.taper); var ln := JNum(s.length);
  for var i := 0 to n - 1 do
  begin
    var fr := (i + 0.5) / n;
    var l := fr * ln;
    var w := (chord * (1 - (1 - taper) * fr)) / RT(((chord * (1 + taper)) / 2) * n * sides(s));
    var dx := -l * Sin(sw); var dy := l * Cos(sw) * Cos(dh); var dz := l * Cos(sw) * Sin(dh);
    result.push(Arr([Variant(V3(at[0] + dx, at[1] + dy, at[2] + dz)), w]));
    if Truthy(s.mirrored) then result.push(Arr([Variant(V3(at[0] + dx, -RT(at[1] + dy), at[2] + dz)), w]));
  end;
end;


function surface(n: TXml; mirrored: Boolean): Variant;
begin
  var dihDef: Float := 90;
  if mirrored then dihDef := 0;
  var s := O(['at', posA(n), 'length', fA(n, 'length', 0), 'chord', fA(n, 'chord', 0), 'taper', clamp(fA(n, 'taper', 1), 0, 2),
    'sweep', clamp(fA(n, 'sweep', 0), -80, 80), 'dihedral', fA(n, 'dihedral', dihDef), 'incidence', fA(n, 'incidence', 0),
    'camber', fA(n, 'camber', 0), 'idrag', fA(n, 'idrag', 1), 'stallAoa', 16, 'stallWidth', 4, 'stallPeak', 1.5, 'flaps', NewArr, 'mirrored', mirrored]);
  var st := child(n, 'stall');
  if Assigned(st) then
  begin
    s.stallAoa := fA(st, 'aoa', 16);
    s.stallWidth := fA(st, 'width', 4);
    s.stallPeak := fA(st, 'peak', 1.5);
  end;
  var lever := driven(n, isFlapsAxis);
  for var c in n.children do
  begin
    var ctl := '';
    if c.tag = 'flap0' then ctl := 'FLAP0' else if c.tag = 'flap1' then ctl := 'FLAP1' else if c.tag = 'slat' then ctl := 'SLAT';
    if (ctl <> '') and hasStr(lever, ctl) then s.flaps.push(O(['start', fA(c, 'start', 0), 'end', fA(c, 'end', 1), 'lift', fA(c, 'lift', 1)]));
  end;
  result := s;
end;

// Rust `cond`: an approach or cruise condition
function cond(n: TXml; fuel: Float): Variant;
begin
  var c := O(['speedKt', fA(n, 'speed', 0), 'altFt', fA(n, 'alt', 0), 'aoaDeg', fA(n, 'aoa', 0), 'fuel', clamp(fA(n, 'fuel', fuel), 0, 1),
    'glideDeg', fA(n, 'glide-angle', 0), 'flaps', 0, 'throttle', JNull, 'solve', NewArr]);
  var thr: TFloatArray := [];
  for var s in n.children do
  begin
    if s.tag <> 'control-setting' then continue;
    var axis := JStr(Coalesce(s.attrs.axis, '')).Trim; var v := fA(s, 'value', 0);
    if isFlapsAxis(axis) then c.flaps := clamp(v, 0, 1)
    else if Truthy(Variant(axis).includes('throttle')) then thr.Add(clamp(v, 0, 1));
  end;
  if thr.Length > 0 then
  begin
    var t: Float := 0;
    for var x in thr do t := t + x;
    c.throttle := t / thr.Length;
  end;
  for var w in n.children do
    if w.tag = 'solve-weight' then c.solve.push(Arr([MathFloor(Max(fA(w, 'idx', 0), 0)), Max(fA(w, 'weight', 0), 0)]));
  result := c;
end;

function density(altFt: Float): Float;
begin
  var h := clamp(altFt * FT, -500, 30000);
  if h < 11000 then result := 1.225 * Pow(1 - 2.25577e-5 * h, 4.25588)
  else result := 0.36392 * Exp(-(h - 11000) / 6341.6);
end;

function emptyEl: TXml;
begin
  asm @result = { tag: '', attrs: {}, children: [], text: '' }; end;
end;

function parseYasim(xml: String): Variant;
begin
  var root := parseXml(xml);
  if not Assigned(root) or (root.tag <> 'airplane') then JSThrow('kein YASim-Flugzeug (kein <airplane>)');
  var a := O(['massLbs', fA(root, 'mass', 0), 'approach', cond(emptyEl, 0), 'cruise', cond(emptyEl, 0), 'cockpit', JNull, 'fuselages', NewArr, 'wing', JNull,
    'mstabs', NewArr, 'tails', NewArr, 'engines', NewArr, 'placed', NewArr, 'gear', NewArr, 'tanks', NewArr, 'weights', NewArr]);
  for var n in root.children do
  begin
    var t := n.tag;
    if t = 'approach' then
    begin
      if JNum(a.approach.speedKt) = 0 then a.approach := cond(n, 0.2);
    end
    else if t = 'cruise' then
    begin
      if JNum(a.cruise.speedKt) = 0 then a.cruise := cond(n, 0.5);
    end
    else if t = 'cockpit' then a.cockpit := posA(n)
    else if t = 'fuselage' then
      a.fuselages.push(Arr([Variant(V3(fA(n, 'ax', 0), fA(n, 'ay', 0), fA(n, 'az', 0))), Variant(V3(fA(n, 'bx', 0), fA(n, 'by', 0), fA(n, 'bz', 0))), fA(n, 'width', 1)]))
    else if t = 'wing' then
    begin
      if not Truthy(a.wing) then a.wing := surface(n, true) else a.mstabs.push(surface(n, true));
    end
    else if t = 'mstab' then a.mstabs.push(surface(n, true))
    else if t = 'hstab' then a.tails.push(surface(n, true))
    else if t = 'vstab' then a.tails.push(surface(n, false))
    else if t = 'jet' then
    begin
      var th := fA(n, 'thrust', 0);
      a.engines.push(O(['kind', 'jet', 'thrust', th, 'afterburner', Max(fA(n, 'afterburner', 0), th)]));
      a.placed.push(Arr([Variant(posA(n)), fA(n, 'mass', 0)]));
    end
    else if t = 'thruster' then a.engines.push(O(['kind', 'jet', 'thrust', fA(n, 'thrust', 0), 'afterburner', 0]))
    else if t = 'rotor' then a.engines.push(O(['kind', 'rotor']))
    else if t = 'propeller' then
    begin
      a.placed.push(Arr([Variant(posA(n)), fA(n, 'mass', 0)]));
      var e: TXml := nil;
      for var c in n.children do
        if (c.tag = 'piston-engine') or (c.tag = 'turbine-engine') then
        begin
          e := c;
          break;
        end;
      if Assigned(e) then
      begin
        var hp := fA(e, 'eng-power', 0);
        var cr := numA(n, 'cruise-power');
        var crHp := hp * 0.75;
        if not IsNullish(cr) then crHp := JNum(cr);
        a.engines.push(O(['kind', 'prop', 'hp', hp, 'cruiseHp', crHp, 'turbine', e.tag = 'turbine-engine', 'radiusM', fA(n, 'radius', 0)]));
      end;
    end
    else if t = 'gear' then
    begin
      var all := driven(n, anyAxis);
      var steer: Float := 0;
      if boolAttr(n, 'castering') then steer := 360 else if hasStr(all, 'STEER') then steer := 60;
      a.gear.push(O(['at', posA(n), 'compression', Max(fA(n, 'compression', 1), 0.02), 'spring', Max(fA(n, 'spring', 1), 0.05), 'damp', Max(fA(n, 'damp', 1), 0.05),
        'retract', (fA(n, 'retract-time', 0) > 0) or hasStr(all, 'EXTEND'), 'steer', steer, 'brake', hasStr(all, 'BRAKE'), 'skid', boolAttr(n, 'skid')]));
    end
    else if t = 'tank' then a.tanks.push(Arr([Variant(posA(n)), Max(fA(n, 'capacity', 0), 0)]))
    else if t = 'ballast' then a.placed.push(Arr([Variant(posA(n)), fA(n, 'mass', 0)]))
    else if t = 'weight' then a.weights.push(posA(n));
  end;
  if JNum(a.massLbs) <= 0 then JSThrow('die Datei nennt keine Masse');
  if (JNum(a.approach.speedKt) <= 0) or (JNum(a.cruise.speedKt) <= 0) then JSThrow('die Datei nennt keinen Anflug oder Reiseflug');
  result := a;
end;

// the surfaces that carry it: the wing, and any other as big as a third of it
function lifting(a: Variant): Variant;
begin
  result := NewArr;
  if not Truthy(a.wing) then exit;
  result.push(a.wing);
  var wa := surfArea(a.wing);
  for var i := 0 to ArrLen(a.mstabs) - 1 do if surfArea(a.mstabs[i]) >= 0.33 * wa then result.push(a.mstabs[i]);
end;

function fuelCap(a: Variant): Float;
begin
  result := 0;
  for var i := 0 to ArrLen(a.tanks) - 1 do result := result + JNum(a.tanks[i][1]);
end;

// the weight (N) at a condition
function weight(a, c: Variant): Float;
begin
  var s: Float := 0;
  for var i := 0 to ArrLen(c.solve) - 1 do s := s + JNum(c.solve[i][1]);
  result := (JNum(a.massLbs) + JNum(c.fuel) * fuelCap(a) + s) * LB * GRAV;
end;

// Rust `masses`: its masses as points (file frame, lbs): [[p, w]]
function masses(a: Variant): Variant;
begin
  var placed: Float := 0;
  for var i := 0 to ArrLen(a.placed) - 1 do placed := placed + Max(JNum(a.placed[i][1]), 0);
  var structure := Max(JNum(a.massLbs) - placed, 0.25 * JNum(a.massLbs));
  var shares := NewArr;
  for var i := 0 to ArrLen(a.fuselages) - 1 do
  begin
    var p := vecOfV(a.fuselages[i][0]); var q := vecOfV(a.fuselages[i][1]); var w := JNum(a.fuselages[i][2]);
    var len := Hypot3(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
    var n := 6;
    for var k := 0 to n - 1 do
    begin
      var t := (k + 0.5) / n;
      shares.push(Arr([Variant(V3(p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t)), (len * w) / n]));
    end;
  end;
  var surfs := NewArr;
  if Truthy(a.wing) then surfs.push(a.wing);
  for var i := 0 to ArrLen(a.mstabs) - 1 do surfs.push(a.mstabs[i]);
  for var i := 0 to ArrLen(a.tails) - 1 do surfs.push(a.tails[i]);
  for var i := 0 to ArrLen(surfs) - 1 do
  begin
    var ar := surfArea(surfs[i]);
    var st := stations(surfs[i]);
    for var k := 0 to ArrLen(st) - 1 do shares.push(Arr([st[k][0], ar * JNum(st[k][1])]));
  end;
  var total: Float := 0;
  for var i := 0 to ArrLen(shares) - 1 do total := total + JNum(shares[i][1]);
  var &out := NewArr;
  if total > 0 then
  begin
    for var i := 0 to ArrLen(shares) - 1 do &out.push(Arr([shares[i][0], (structure * JNum(shares[i][1])) / total]));
  end
  else &out.push(Arr([Variant(V3(0, 0, 0)), structure]));
  for var i := 0 to ArrLen(a.placed) - 1 do if JNum(a.placed[i][1]) > 0 then &out.push(a.placed[i]);
  for var i := 0 to ArrLen(a.tanks) - 1 do &out.push(Arr([a.tanks[i][0], 0.5 * JNum(a.tanks[i][1])]));
  for var i := 0 to ArrLen(a.approach.solve) - 1 do
  begin
    var ix := Round(JNum(a.approach.solve[i][0]));
    if Truthy(a.weights[ix]) then &out.push(Arr([a.weights[ix], a.approach.solve[i][1]]));
  end;
  result := &out;
end;

// Rust `cg`: the centre of gravity, kept where the gear can carry it
function centre(a, ms: Variant): TVec;
begin
  var mt: Float := 0;
  for var i := 0 to ArrLen(ms) - 1 do mt := mt + JNum(ms[i][1]);
  var m := Max(mt, 1e-9);
  var cg: TVec := [0.0, 0.0, 0.0];
  for var i := 0 to ArrLen(ms) - 1 do
  begin
    var p := vecOfV(ms[i][0]); var w := JNum(ms[i][1]);
    for var k := 0 to 2 do cg[k] := cg[k] + (p[k] * w) / m;
  end;
  var sd: TFloatArray := []; var cn: TFloatArray := [];
  for var i := 0 to ArrLen(a.gear) - 1 do
  begin
    var g := a.gear[i];
    if Truthy(g.skid) then continue;
    if Abs(JNum(g.at[1])) >= 0.3 then sd.Add(JNum(g.at[0])) else cn.Add(JNum(g.at[0]));
  end;
  if sd.Length > 0 then
  begin
    var s: Float := 0;
    for var x in sd do s := s + x;
    var main := s / sd.Length;
    var nose := -MaxFloatJS; var tail := MaxFloatJS;
    for var x in cn do
    begin
      nose := Max(nose, x);
      tail := Min(tail, x);
    end;
    if nose > main + 0.3 then
    begin
      var wb := nose - main;
      cg[0] := clamp(cg[0], main + 0.05 * wb, main + 0.4 * wb);
    end
    else if tail < main - 0.3 then
    begin
      var wb := main - tail;
      cg[0] := clamp(cg[0], main - 0.3 * wb, main - 0.04 * wb);
    end;
  end;
  result := cg;
end;


function polarOf(a: Variant): Variant;
begin
  var lf := lifting(a);
  if ArrLen(lf) = 0 then JSThrow('die Datei nennt keinen Flügel');
  var w := lf[0];
  var area: Float := 0; var span: Float := 0;
  for var i := 0 to ArrLen(lf) - 1 do
  begin
    area := area + refArea(lf[i]);
    span := Max(span, surfSpan(lf[i]));
  end;
  if (area <= 0.1) or (span <= 0.3) then JSThrow('die Datei nennt keinen Flügel');
  var cm: Float := 0;
  for var i := 0 to ArrLen(lf) - 1 do cm := cm + mac(lf[i]) * refArea(lf[i]);
  var chord := cm / area;
  var ar := (span * span) / area;
  var tanSw := Tan(JNum(w.sweep) * D2R);
  // a finite swept wing's lift slope (per radian), for when the approach doesn't give one
  var slopeTh := (2 * PI * ar) / (2 + Sqrt(4 + ar * ar * (1 + tanSw * tanSw)));
  // the flaps: their lift factor over the share of the lifting area they cover
  var fg: Float := 0;
  for var i := 0 to ArrLen(lf) - 1 do
  begin
    var x := lf[i];
    var t: Float := 0;
    for var k := 0 to ArrLen(x.flaps) - 1 do
    begin
      var fl := x.flaps[k];
      t := t + Max(JNum(fl.lift) - 1, 0) * share(x, JNum(fl.start), JNum(fl['end']));
    end;
    fg := fg + t * refArea(x);
  end;
  var flapGain := fg / area;

  // approach: lift carries the weight at its angle of attack
  var ap := a.approach;
  var vap := JNum(ap.speedKt) * KT;
  var qAp := 0.5 * density(JNum(ap.altFt)) * (vap * vap);
  var clAp := (weight(a, ap) / RT(qAp * area)) * Cos(JNum(ap.glideDeg) * D2R);
  var clApClean := clAp / (1 + flapGain * JNum(ap.flaps));
  // the wing lifts from its zero-lift angle: its incidence and camber
  var stallBody := JNum(w.stallAoa) - JNum(w.incidence);
  var zero := -JNum(w.incidence) - clamp(JNum(w.camber), 0, 0.5) * JNum(w.stallAoa);
  var spanDeg := JNum(ap.aoaDeg) - zero;
  var sl: Float := slopeTh;
  if spanDeg > 1.5 then sl := clApClean / RT(spanDeg * D2R);
  var slope := clamp(sl, 2, 6.5);
  var cl0 := clamp(clApClean - slope * JNum(ap.aoaDeg) * D2R, -0.3, 1);
  var stall := clamp(stallBody, 9, 30);
  var clAt := lambda (x: Float): Float => cl0 + slope * x * D2R;
  if clAt(stall) > 3 then stall := (3 - cl0) / slope / D2R
  else if clAt(stall) < 0.8 then stall := Min((0.8 - cl0) / slope / D2R, 30);
  var clMax := clAt(stall);
  var width := clamp(JNum(w.stallWidth), 1, 15);
  var post := clMax / clamp(JNum(w.stallPeak), 1.05, 3);
  var curve := function (x: Float): Float
    begin
      if x <= stall then exit(clAt(Max(x, -stall)));
      if x <= 45 then
      begin
        var t := Min((x - stall) / width, 1);
        exit(clMax + (post - clMax) * t * t * (3 - 2 * t));
      end;
      result := post * Max((90 - x) / 45, 0);
    end;
  var alphas: TFloatArray := [];
  for var k := -40 to 180 do alphas.Add(k * 0.5);
  alphas.Add(stall);
  asm (@alphas).sort((p, q) => p - q); end;
  var lift := NewArr;
  for var i := 0 to alphas.Length - 1 do
    if (i = 0) or (Abs(alphas[i] - alphas[i - 1]) >= 1e-6) then lift.push(Arr([alphas[i], curve(alphas[i])]));
  var flapCl := clamp(clApClean, 0.3, clMax) * flapGain;

  // cruise: the engines' thrust (or the glide) meets the drag
  var cr := a.cruise;
  var rho := density(JNum(cr.altFt)); var v := JNum(cr.speedKt) * KT;
  var qCr := 0.5 * rho * v * v;
  var clCr := weight(a, cr) / RT(qCr * area);
  var thr: Float := 1;
  if not IsNullish(cr.throttle) then thr := JNum(cr.throttle);
  var thrust: Float := 0;
  for var i := 0 to ArrLen(a.engines) - 1 do
  begin
    var e := a.engines[i];
    var k := JStr(e.kind);
    if k = 'prop' then thrust := thrust + (0.85 * JNum(e.cruiseHp) * 745.7) / Max(v, 10)
    else if k = 'jet' then thrust := thrust + (JNum(e.thrust) * 4.44822 * thr * rho) / 1.225;
  end;
  var drag: Float;
  if (JNum(cr.glideDeg) > 0) or (thrust <= 0) then drag := weight(a, cr) * Tan(clamp(JNum(cr.glideDeg), 1, 20) * D2R) else drag := thrust;
  var k := clamp(JNum(w.idrag), 0.3, 3) / RT(PI * 0.8 * ar);
  var cd0 := clamp(drag / RT(qCr * area) - k * clCr * clCr, 0.012, 0.12);
  var retracts := false;
  for var i := 0 to ArrLen(a.gear) - 1 do if Truthy(a.gear[i].retract) then retracts := true;
  var cdGear: Float := 0;
  if retracts then cdGear := clamp(0.2 * cd0, 0.004, 0.025);
  var polar := O(['lift', lift, 'flapCl', flapCl, 'cdFlap', 0.08 * flapCl, 'cd0', cd0, 'k', k, 'cdGear', cdGear]);
  result := O(['polar', polar, 'area', area, 'span', span, 'mac', chord]);
end;

// file frame to JSBSim's structural one: x aft, y right, z up, in feet
function stv(p: Variant): TVec;
begin
  result := [-JNum(p[0]) / FT, -JNum(p[1]) / FT, JNum(p[2]) / FT];
end;

// Rust `Airplane::contacts`: the gear as JSBSim contacts, at most MAX_GEAR wheels (the nearest merged)
function contacts(a: Variant; const cg: TVec; ms: Variant): Variant;
begin
  var mt: Float := 0;
  for var i := 0 to ArrLen(ms) - 1 do mt := mt + JNum(ms[i][1]);
  var kg := mt * LB;
  var wheels := NewArr;
  for var i := 0 to ArrLen(a.gear) - 1 do
  begin
    var g := a.gear[i];
    if Truthy(g.skid) or not (JNum(g.at[2]) < cg[2]) then continue;
    var gc: Variant;
    asm @gc = { ...(@g), at: [...(@g).at] }; end;
    wheels.push(Arr([gc, 1]));
  end;
  while ArrLen(wheels) > MAX_GEAR do
  begin
    var bi := 0; var bj := 1; var bd := MaxFloatJS;
    for var i := 0 to ArrLen(wheels) - 1 do
      for var j := i + 1 to ArrLen(wheels) - 1 do
      begin
        var p := wheels[i][0].at; var q := wheels[j][0].at;
        var d := Hypot2(JNum(p[0]) - JNum(q[0]), JNum(p[1]) - JNum(q[1]));
        if d < bd then
        begin
          bi := i;
          bj := j;
          bd := d;
        end;
      end;
    var removed := wheels.splice(bj, 1)[0];
    var b := removed[0]; var nb := JNum(removed[1]);
    var e := wheels[bi];
    var g := e[0]; var na := JNum(e[1]);
    var t := nb / (na + nb);
    for var k := 0 to 2 do g.at[k] := JNum(g.at[k]) + (JNum(b.at[k]) - JNum(g.at[k])) * t;
    g.at[2] := Min(JNum(g.at[2]), JNum(b.at[2]));
    g.spring := JNum(g.spring) + JNum(b.spring);
    g.damp := Max(JNum(g.damp), JNum(b.damp));
    g.retract := Truthy(g.retract) or Truthy(b.retract);
    g.brake := Truthy(g.brake) or Truthy(b.brake);
    g.steer := Max(JNum(g.steer), JNum(b.steer));
    e[1] := na + nb;
  end;
  var n := Max(ArrLen(wheels), 1);
  var &out := NewArr;
  for var i := 0 to ArrLen(wheels) - 1 do
  begin
    var g := wheels[i][0];
    var load := (kg * GRAV) / n;
    var k := (JNum(g.spring) * 3 * load) / JNum(g.compression);
    var c := JNum(g.damp) * 0.5 * 2 * Sqrt((k * load) / GRAV);
    &out.push(O(['bogey', true, 'at', stv(g.at), 'spring', k / 14.5939, 'damping', c / 14.5939, 'maxSteer', g.steer, 'brakes', g.brake, 'retractable', g.retract]));
  end;
  for var i := 0 to ArrLen(a.gear) - 1 do
  begin
    var g := a.gear[i];
    if Truthy(g.skid) or (JNum(g.at[2]) >= cg[2]) then
      &out.push(O(['bogey', false, 'at', stv(g.at), 'spring', 0, 'damping', 0, 'maxSteer', 0, 'brakes', false, 'retractable', false]));
  end;
  result := &out;
end;

function yasimToJsbsim(a: Variant; const name: String): Variant;
begin
  var po := polarOf(a);
  var area := JNum(po.area); var span := JNum(po.span); var chord := JNum(po.mac);
  var ms := masses(a);
  var cg := centre(a, ms);
  var j := emptyAircraft;
  j.name := name;
  j.source := 'YASim';
  j.wingAreaFt2 := area / RT(FT * FT);
  j.spanFt := span / FT;
  j.chordFt := chord / FT;
  j.emptyLbs := a.massLbs;
  var ps: Float := 0;
  for var i := 0 to ArrLen(a.approach.solve) - 1 do ps := ps + JNum(a.approach.solve[i][1]);
  j.pointsLbs := ps;
  j.fuelCapLbs := fuelCap(a);
  j.fuelLbs := 0.5 * JNum(j.fuelCapLbs);
  j.weightLbs := JNum(j.emptyLbs) + JNum(j.pointsLbs) + JNum(j.fuelCapLbs);
  // inertia about the centre of gravity (slug ft²): roll, pitch, yaw
  var ii: TVec := [0.0, 0.0, 0.0];
  for var i := 0 to ArrLen(ms) - 1 do
  begin
    var p := vecOfV(ms[i][0]); var w := JNum(ms[i][1]);
    var x := p[0] - cg[0]; var y := p[1] - cg[1]; var z := p[2] - cg[2];
    var kg := w * LB;
    ii[0] := ii[0] + kg * RT(y * y + z * z);
    ii[1] := ii[1] + kg * RT(x * x + z * z);
    ii[2] := ii[2] + kg * RT(x * x + y * y);
  end;
  j.inertia := V3(ii[0] / 1.35582, ii[1] / 1.35582, ii[2] / 1.35582);
  j.cg := stv(Variant(cg));
  j.vrp := V3(0, 0, 0);
  if Truthy(a.cockpit) then j.eye := stv(a.cockpit) else j.eye := JNull;
  j.contacts := contacts(a, cg, ms);
  setPolar(j, po.polar);
  result := j;
end;

end.
