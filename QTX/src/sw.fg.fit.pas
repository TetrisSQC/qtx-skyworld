unit sw.fg.fit;

// 1:1 port of NativeJS/src/fg/fit.js
// A FlightGear aircraft flown with our flight model (port of the fitting part
// of src/hangar.rs: `read_entry`/`load`/`read_yasim` for reading, `fit_aero`
// and `fit` for the fit). Its JSBSim file (sw.fg.jsbsim), or its YASim file
// solved into one (sw.fg.yasim), is evaluated at a range of angles of attack;
// the lift and drag curves are fitted to our model's terms by least squares,
// and one of our types (the base) is copied with its mass, inertia, wing,
// flaps, fuel, engine power and speeds replaced. The base keeps its cockpit,
// instruments and sounds; given its own 3D model file (`fg.model`) it gets
// its own geometry too (`ownGeometry`) and is drawn with that model (sw.fg.model).
//
// The bases are Rust's: a propeller aircraft flies on the C172, a jet with
// afterburners or under 25 t (half fuelled) on the F/A-18, a heavier one on the 747.
// Specs are JS objects (TSpec = Variant). JS FitError is a native Error with
// `fitError` set (fitAircraft tells them from other failures by it).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.aircraft.c172_spec, sw.aircraft.b747_spec, sw.aircraft.fa18_spec,
  sw.fg.import, sw.fg.jsbsim, sw.fg.yasim;

// the bases the fit can choose, and those that exist in the browser
function BASE_NAMES: Variant;
function BASES: Variant;
function AVAILABLE: Variant;
// hangar.rs's choice of base
function baseFor(prop, augmented: Boolean; massHalf: Float): String;
// a deep, unfrozen copy (functions are shared)
function cloneSpec(o: Variant): Variant;
// hangar.rs `least_squares`: a line through points, [intercept, slope]
function leastSquares(pts: Variant): TFloatArray;
// hangar.rs `fit_aero`: the lift and drag curves of a JSBSim aircraft at `kt` (throws a fit error)
function fitAero(j: Variant; kt: Float): Variant;
// hangar.rs `thousands`: "12 345"
function thousands(v: Float): String;
// hangar.rs `display_name`
function displayName(j: Variant; const folder: String): String;
// hangar.rs `fit`: { ok:true, base, spec, notes, summary } or { ok:false, why, base?, summary? }. opts: {folder, name, available, fg}
function fit(j, parts, opts: Variant): Variant;
// hangar.rs `own_geometry`
procedure ownGeometry(s, base, j, fg: Variant; const folder: String; mass, m, span: Float);
// hangar.rs `read_yasim`: {j, parts}
function readYasim(xml: String; aset: Variant; const folder: String): Variant;
// Reads an aircraft's flight model through get and fits it (a promise). opts: {available, folder, name}
function fitAircraft(get, aset, opts: Variant): Variant;

implementation

function LB: Float; begin result := 0.453592; end;
function FT: Float; begin result := 0.3048; end;
function KT: Float; begin result := 0.514444; end;
function RHO: Float; begin result := 1.225; end;
function D2R: Float; begin result := PI / 180; end;
// the radius (m) of the base's propeller (C172RG: 76 in)
function PROP_R_BASE: Float; begin result := 0.965; end;

function MaxFloatV: Float; begin asm @result = Number.MAX_VALUE; end; end;

function clamp(x, lo, hi: Float): Float;
begin
  result := Min(Max(x, lo), hi);
end;

var FNAMES, FBASES: Variant;

function BASE_NAMES: Variant;
begin
  if not Truthy(FNAMES) then FNAMES := O(['c172', 'Cessna 172RG', 'fa18', 'F/A-18 Hornet', 'b747', 'Boeing 747']);
  result := FNAMES;
end;

function BASES: Variant;
begin
  if not Truthy(FBASES) then FBASES := O(['c172', C172, 'fa18', FA18, 'b747', B747]);
  result := FBASES;
end;

function AVAILABLE: Variant;
begin
  asm @result = Object.keys(@FBASES || {}); end;
  if ArrLen(result) = 0 then
  begin
    var b := BASES;
    asm @result = Object.keys(@b); end;
  end;
end;

function baseFor(prop, augmented: Boolean; massHalf: Float): String;
begin
  if prop then result := 'c172'
  else if augmented or (massHalf < 25000) then result := 'fa18'
  else result := 'b747';
end;

function cloneSpec(o: Variant): Variant;
begin
  asm
    {
    const clone = (o) => {
      if (Array.isArray(o)) return o.map(clone);
      if (o && typeof o === 'object') {
        const out = {};
        for (const [k, v] of Object.entries(o)) out[k] = clone(v);
        return out;
      }
      return o;
    };
    @result = clone(@o);
    }
  end;
end;

function leastSquares(pts: Variant): TFloatArray;
begin
  var n := ArrLen(pts);
  var sx: Float := 0; var sy: Float := 0;
  for var i := 0 to n - 1 do
  begin
    sx := sx + JNum(pts[i][0]);
    sy := sy + JNum(pts[i][1]);
  end;
  var mx := sx / n; var my := sy / n;
  var sxx: Float := 0; var sxy: Float := 0;
  for var i := 0 to n - 1 do
  begin
    var dx := JNum(pts[i][0]) - mx;
    sxx := sxx + dx * dx;
  end;
  for var i := 0 to n - 1 do sxy := sxy + (JNum(pts[i][0]) - mx) * (JNum(pts[i][1]) - my);
  var b: Float := 0;
  if sxx > 0 then b := sxy / sxx;
  result := [my - b * mx, b];
end;

// a fit error (FitError): a native Error the callers tell by its flag
procedure fitFail(const why: String);
begin
  asm { const e = new Error(@why); e.fitError = true; throw e; } end;
end;

function isFitError(e: Variant): Boolean;
begin
  asm @result = !!((@e) && (@e).fitError); end;
end;

function fx(x: Float; d: Integer): String;
begin
  asm @result = (@x).toFixed(@d); end;
end;

function fitAero(j: Variant; kt: Float): Variant;
var
  missing: Variant;
  fmaxD: Float;

  function coef(alpha, flaps, gear: Float): TFloatArray;
  begin
    var p := state(j, kt, alpha, 0, 0.002377, [0.0, 0.0, 0.0], flaps, fmaxD, 0, 0, 0);
    p.setP('gear/gear-pos-norm', gear);
    p.setP('gear/gear-cmd-norm', gear);
    // (out of ground effect, at the speed of the fit)
    p.setP('aero/h_b-mac-ft', 1000);
    p.setP('aero/h_b-cg-ft', 1000);
    p.setP('position/h-agl-ft', 5000);
    p.setP('position/h-sl-ft', 5000);
    result := coefficients(j, p);
    var ms := p.missing;
    asm for (const m of @ms) (@missing).add(m); end;
  end;

  function peak(flaps: Float): TFloatArray;
  begin
    var m: TFloatArray := [0.0, -MaxFloatV];
    for var k := -20 to 450 do
    begin
      var a := k * 0.1;
      var cl := coef(a, flaps, 0)[0];
      if cl > m[1] then m := [a, cl];
    end;
    result := m;
  end;

  // A table that never stops climbing (no stall modelled, or a fighter's
  // vortex lift): its stall is taken where a wing of its kind would be.
  function held(const pk: TFloatArray; flaps: Float): TFloatArray;
  begin
    if pk[0] < 44 then exit(pk);
    var at: Float := 16;
    if kt > 120 then at := 30;
    if flaps > 0 then at := at - 2;
    result := [at, coef(at, flaps, 0)[0]];
  end;

begin
  fmaxD := 30;
  if not IsNullish(j.flapsMaxDeg) then fmaxD := JNum(j.flapsMaxDeg);
  missing := NewSet;
  var lin := NewArr;
  for var k := -2 to 4 do lin.push(Arr([k * 2, Variant(coef(k * 2, 0, 0))]));
  var p1 := NewArr; var p2 := NewArr;
  for var i := 0 to ArrLen(lin) - 1 do
  begin
    var c := lin[i][1];
    p1.push(Arr([JNum(lin[i][0]) * D2R, c[0]]));
    p2.push(Arr([JNum(c[0]) * JNum(c[0]), c[1]]));
  end;
  var ls1 := leastSquares(p1); var ls2 := leastSquares(p2);
  var cl0 := ls1[0]; var clA := ls1[1];
  var cd0 := ls2[0]; var kFit := ls2[1];
  var h0 := held(peak(0), 0);
  var h1 := held(peak(fmaxD), fmaxD);
  var a0 := h0[0]; var clm0 := h0[1];
  var a1 := h1[0]; var clm1 := h1[1];
  var c0 := coef(0, 0, 0);
  var cf := coef(0, fmaxD, 0);
  var cg := coef(0, 0, 1);
  var ar := (JNum(j.spanFt) * JNum(j.spanFt)) / Max(JNum(j.wingAreaFt2), 1e-6);
  var kInd: Float;
  if (kFit >= 0.01) and (kFit < 0.4) then kInd := kFit else kInd := 1 / RT(PI * 0.75 * Max(ar, 1));
  var a := O(['cl0', cl0, 'clA', clA, 'cd0', Max(cd0, 0.008), 'kInd', kInd, 'cdGear', clamp(cg[1] - c0[1], 0, 0.05), 'clMax', clm0,
    'clMaxFlaps', Max(clm1, clm0), 'stallAlpha', a0 * D2R, 'stallFlap', Max(a0 - a1, 0) * D2R, 'flapCl', Max(cf[0] - c0[0], 0),
    'cdFlap', Max(cf[1] - c0[1], 0), 'missing', missing]);
  if not IsFiniteJS(clA) or not ((clA >= 1) and (clA <= 9)) then fitFail('Die Auftriebskurve passt nicht zu unserer (Steigung ' + fx(clA, 2) + ' pro Radiant)');
  if not ((cd0 >= 0.008) and (cd0 <= 0.2)) then fitFail('Der Widerstand passt nicht zu unserem (CD0 ' + fx(cd0, 3) + ')');
  var sa := JNum(a.stallAlpha);
  if not ((clm0 >= 0.5) and (clm0 <= 3.5)) or (sa < 5 * D2R) or (sa > 44 * D2R) then
    fitFail('Der Strömungsabriss passt nicht zu unserem (CL max ' + fx(clm0, 2) + ' bei ' + fx(sa / D2R, 0) + '°)');
  result := a;
end;


// hangar.rs `our_cl_max`: roughly the most lift one of our types makes
function ourClMax(s: Variant; flaps: Boolean): Float;
begin
  if flaps then result := JNum(s.cl0) + JNum(s.clA) * (JNum(s.stallAlpha) - JNum(s.stallFlap)) + JNum(s.flapCl)
  else result := JNum(s.cl0) + JNum(s.clA) * (JNum(s.stallAlpha) - 0) + 0;
end;

// hangar.rs `stall_speed` (m/s)
function stallSpeed(mass, area, cl: Float): Float;
begin
  result := Sqrt((2 * mass * 9.81) / RT(RHO * area * Max(cl, 0.2)));
end;

// hangar.rs `top_speed`: level flight at sea level, power (W) or thrust (N) against parasite drag
function topSpeed(prop: Boolean; pt, area, cd0: Float): Float;
begin
  if prop then
  begin
    var x := (2 * 0.8 * pt) / RT(RHO * area * cd0);
    asm @result = Math.cbrt(@x); end;
  end
  else result := Min(Sqrt((2 * 0.85 * pt) / RT(RHO * area * cd0)), 320);
end;

function thousands(v: Float): String;
begin
  asm
    {
    const s = Math.round(@v).toFixed(0);
    let o = '';
    for (let i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 === 0 && s[i - 1] !== '-') o += ' '; // (a narrow no-break space, as the original)
      o += s[i];
    }
    @result = o;
    }
  end;
end;

function displayName(j: Variant; const folder: String): String;
begin
  var n := JStr(j.name).Trim;
  var vague := (Length(folder) > Length(n)) and folder.ToLower.StartsWith(n.ToLower);
  if (n = '') or (n = '?') or (n.ToLower = 'none') or (Length(n) > 40) or vague then result := folder else result := n;
end;

function fitInner(j, parts: Variant; const folder, name: String; available, fg: Variant): Variant; forward;

function fit(j, parts, opts: Variant): Variant;
begin
  var inner := function: Variant
    begin
      result := fitInner(j, parts, JStr(Coalesce(opts.folder, '')), JStr(Coalesce(opts.name, '')), Coalesce(opts.available, AVAILABLE), Coalesce(opts.fg, JNull));
    end;
  asm
    {
    try {
      @result = (@inner)();
    } catch (e) {
      if (e && e.fitError) @result = { ok: false, why: e.message };
      else throw e;
    }
    }
  end;
end;

function hasStrV(list: Variant; const s: String): Boolean;
begin
  asm @result = (@list).includes(@s); end;
end;

function f1(x: Float): String; begin asm @result = (@x).toFixed(1).replace('.', ','); end; end;
function f2(x: Float): String; begin asm @result = (@x).toFixed(2).replace('.', ','); end; end;

function fitInner(j, parts: Variant; const folder, name: String; available, fg: Variant): Variant;
begin
  if (JNum(j.wingAreaFt2) <= 0) or (JNum(j.spanFt) <= 0) then fitFail('Die Datei nennt keinen Flügel');
  if ArrLen(parts) = 0 then fitFail('Es hat kein Triebwerk: Segelflugzeuge, Ballone und Ähnliches sind noch nicht fliegbar');
  var n := ArrLen(parts);
  var eng := NewArr; var th := NewArr;
  for var i := 0 to n - 1 do
  begin
    eng.push(parts[i][0]);
    if Truthy(parts[i][1]) then th.push(parts[i][1]);
  end;
  for var i := 0 to n - 1 do if not Truthy(eng[i]) then fitFail('Eine seiner Triebwerksdateien fehlt');
  for var i := 0 to ArrLen(th) - 1 do if JStr(th[i].kind) = 'rotor' then fitFail('Es ist ein Hubschrauber: Rotoren sind noch nicht fliegbar');
  for var i := 0 to n - 1 do if JStr(eng[i].kind) = 'rocket_engine' then fitFail('Es hat Raketenantrieb: Raketen sind noch nicht fliegbar');
  for var i := 0 to n - 1 do if JStr(eng[i].kind) = 'electric_engine' then fitFail('Elektromotoren sind noch nicht fliegbar');
  var prop := false;
  for var i := 0 to ArrLen(th) - 1 do if JStr(th[i].kind) = 'propeller' then prop := true;
  var augmented := false;
  for var i := 0 to n - 1 do if Truthy(eng[i].augmented) and (JNum(eng[i].max) > JNum(eng[i].mil) * 1.05) then augmented := true;
  // Power (W) for a propeller, dry and wet thrust (N) for a jet. A turbine
  // driving a propeller gives its rating as thrust: about 2.2 lbf per shaft hp.
  var hp: Float := 0; var milS: Float := 0; var wetS: Float := 0;
  for var i := 0 to n - 1 do
  begin
    var e := eng[i];
    if JNum(e.hp) > 0 then hp := hp + JNum(e.hp) else hp := hp + JNum(e.mil) / 2.2;
    milS := milS + JNum(e.mil);
    wetS := wetS + JNum(e.max);
  end;
  var mil := milS * 4.44822; var wet := wetS * 4.44822;
  if (prop and (hp <= 0)) or (not prop and (mil <= 0)) then fitFail('Seine Triebwerke liefern keine Leistung, die unser Modell nutzen kann');
  var massHalf: Float;
  if JNum(j.emptyLbs) > 0 then massHalf := (JNum(j.emptyLbs) + JNum(j.pointsLbs) + 0.5 * JNum(j.fuelCapLbs)) * LB else massHalf := JNum(j.weightLbs) * LB;
  if massHalf < 50 then fitFail('Die Datei nennt keine Masse');
  // (hangar.rs: a fighter or a small jet flies on the F/A-18, a big one on the 747)
  var baseKey := baseFor(prop, augmented, massHalf);
  var ktFit: Float := 160;
  if prop then ktFit := 90;
  var a := fitAero(j, ktFit);
  var area := JNum(j.wingAreaFt2) * FT * FT;
  var span := JNum(j.spanFt) * FT;
  var vs := stallSpeed(massHalf, area, JNum(a.clMax));
  var vsF := stallSpeed(massHalf, area, JNum(a.clMaxFlaps));
  var power := mil;
  if prop then power := hp * 745.7;

  // What it is called, what it is.
  var title := name;
  if title = '' then title := displayName(j, folder);
  var kind: String;
  if prop then
  begin
    if n = 1 then kind := 'Propeller-Einmot' else if n = 2 then kind := 'Propeller-Zweimot' else kind := 'Propeller, ' + IntToStr(n) + ' Triebwerke';
  end
  else if n = 1 then kind := 'Jet'
  else kind := 'Jet, ' + IntToStr(n) + ' Triebwerke';
  var powerS: String;
  if prop then powerS := thousands(hp) + ' hp'
  else if augmented then powerS := thousands(mil / 1000) + ' kN (' + thousands(wet / 1000) + ' kN mit Nachbrenner)'
  else powerS := thousands(mil / 1000) + ' kN';
  var summary := O(['kind', kind, 'massKg', massHalf, 'spanM', span, 'power', powerS, 'stallKt', vs / KT, 'vmaxKt', NaN, 'body', BASE_NAMES[baseKey],
    'ownModel', Truthy(fg) and Truthy(fg.model), 'fdm', j.source]);

  var base: Variant := JNull;
  if hasStrV(available, baseKey) then base := BASES[baseKey];
  if not Truthy(base) then
  begin
    summary.vmaxKt := topSpeed(prop, power, area, JNum(a.cd0)) / KT;
    exit(O(['ok', false, 'why', title + ' würde als ' + JStr(BASE_NAMES[baseKey]) + ' fliegen, und diese Basis gibt es im Browser noch nicht', 'base', baseKey, 'summary', summary]));
  end;
  var m := massHalf / JNum(base.mass);
  var s := cloneSpec(base);

  // Mass, balance, fuel.
  s.mass := massHalf;
  if JNum(j.fuelCapLbs) > 0 then s.fuelKg := JNum(j.fuelCapLbs) * LB else s.fuelKg := JNum(base.fuelKg) * m;
  s.payload := Arr([JNum(base.payload[0]) * m, JNum(base.payload[1]) * m, base.payload[2]]);
  if JNum(j.chordFt) > 0 then s.mac := JNum(j.chordFt) * FT else s.mac := area / span;
  // (ours: pitch, yaw, roll; JSBSim's: roll ixx, pitch iyy, yaw izz)
  if (JNum(j.inertia[0]) > 0) and (JNum(j.inertia[1]) > 0) and (JNum(j.inertia[2]) > 0) then
    s.inertia := Arr([JNum(j.inertia[1]) * 1.35582, JNum(j.inertia[2]) * 1.35582, JNum(j.inertia[0]) * 1.35582])
  else s.inertia := Arr([JNum(base.inertia[0]) * m, JNum(base.inertia[1]) * m, JNum(base.inertia[2]) * m]);

  // The wing.
  s.wingArea := area;
  s.b := span;
  s.cl0 := a.cl0;
  s.clA := a.clA;
  s.cd0 := a.cd0;
  s.kInd := a.kInd;
  if JNum(base.gearRate) > 0 then s.cdGear := Max(JNum(a.cdGear), 0.004) else s.cdGear := 0;
  var fs := JNum(base.cdFlap[0]) + JNum(base.cdFlap[1]);
  var fk: Float := 1;
  if fs > 0 then fk := JNum(a.cdFlap) / fs;
  s.cdFlap := Arr([JNum(base.cdFlap[0]) * fk, JNum(base.cdFlap[1]) * fk]);
  s.flapCl := a.flapCl;
  s.stallAlpha := a.stallAlpha;
  s.stallFlap := a.stallFlap;
  s.alphaTrim := Min(JNum(base.alphaTrim), JNum(a.stallAlpha) * 0.85);

  // Speeds: ours scaled by how its stall and top speeds compare with the base's.
  var vsBase := stallSpeed(JNum(base.mass), JNum(base.wingArea), ourClMax(base, false));
  var vsfBase := stallSpeed(JNum(base.mass), JNum(base.wingArea), ourClMax(base, true));
  var basePower: Float;
  if JStr(base.engine.kind) = EngineKind_Piston then basePower := JNum(base.engine.power) else basePower := JNum(base.engine.thrust) * JNum(base.engine.n);
  var vmax := topSpeed(prop, power, area, JNum(a.cd0));
  var vmaxBase := topSpeed(prop, basePower, JNum(base.wingArea), JNum(base.cd0));
  var r := clamp(vmax / vmaxBase, 0.35, 3);
  s.vne := Max(JNum(base.vne) * r, vs * 1.9);
  s.flutterV := JNum(s.vne) + (JNum(base.flutterV) - JNum(base.vne)) * r;
  s.cruise := clamp(JNum(base.cruise) * r, vs * 1.4, JNum(s.vne) * 0.85);
  var fr := vsF / vsfBase;
  var vfe := NewArr;
  for var i := 0 to ArrLen(base.vfe) - 1 do vfe.push(JNum(base.vfe[i]) * fr);
  s.vfe := vfe;
  s.approach := Arr([Max(vsF * 1.3, JNum(base.approach[0]) * fr * 0.9), base.approach[1]]);
  var q := vs / vsBase;
  s.handling.qRef := JNum(base.handling.qRef) * RT(q * q);

  // Engines.
  var p := power / basePower;
  var e := s.engine;
  if JStr(e.kind) = EngineKind_Piston then
  begin
    e.power := power;
    // The propeller takes p times the power at r times the speed, so it
    // gives p / r times the thrust (the same efficiency, not r times it).
    // Standing still no propeller gives more than momentum theory allows,
    // T ~ P^(2/3) A^(1/3) (the base's efficiency).
    var rs: TFloatArray := [];
    for var i := 0 to n - 1 do
    begin
      var x: Float := 0;
      if Truthy(parts[i][1]) and Truthy(parts[i][1].radiusM) then x := JNum(parts[i][1].radiusM);
      if x > 0 then rs.Add(x);
    end;
    // (its disks against the base's one: by their radius, else each the base's size)
    var rBase := PROP_R_BASE;
    if JNum(base.engine.propD) > 0 then rBase := JNum(base.engine.propD) / 2;
    var disk: Float := n;
    if rs.Length > 0 then
    begin
      var ss: Float := 0;
      for var x in rs do ss := ss + x * x;
      disk := (n * ss) / rs.Length / (rBase * rBase);
    end;
    var cb: Float;
    var pp := p * p * disk;
    asm @cb = Math.cbrt(@pp); end;
    var tk := Min(p / r, cb);
    e.ct0 := JNum(e.ct0) * tk;
    e.cp0 := JNum(e.cp0) * p;
    e.staticThrust := JNum(e.staticThrust) * tk;
    e.fric0 := JNum(e.fric0) * p;
    e.fric1 := JNum(e.fric1) * p;
    e.propI := JNum(e.propI) * Sqrt(p);
    // a coarser pitch for a faster aircraft: thrust runs out at a higher speed
    e.jT := JNum(e.jT) * r;
    e.jP := JNum(e.jP) * r;
  end
  else if JStr(e.kind) = EngineKind_Fan then
  begin
    e.thrust := mil / JNum(e.n);
    if augmented then e.boost := wet / mil else e.boost := 1;
  end;
  var ff2: Float := JNum(base.fuelFlow[1]) * p;
  if augmented then ff2 := JNum(base.fuelFlow[1]) * p * (1 + 2.5 * (wet / mil - 1));
  s.fuelFlow := Arr([JNum(base.fuelFlow[0]) * p, JNum(base.fuelFlow[1]) * p, ff2]);

  // The gear and the airframe on the ground carry the new mass.
  var gear := NewArr;
  for var i := 0 to ArrLen(base.gear) - 1 do
  begin
    var l := base.gear[i];
    var c := cloneSpec(l);
    c.k := JNum(l.k) * m;
    c.c := JNum(l.c) * m;
    c.nfMax := JNum(l.nfMax) * m;
    c.sideK := JNum(l.sideK) * m;
    c.rollK := JNum(l.rollK) * m;
    c.brakeK := JNum(l.brakeK) * m;
    gear.push(c);
  end;
  s.gear := gear;
  var hull: Variant;
  var sh := s.hull;
  asm @hull = { ...(@sh) }; end;
  hull.k := JNum(base.hull.k) * m;
  hull.c := JNum(base.hull.c) * m;
  hull.nfMax := JNum(base.hull.nfMax) * m;
  hull.drag := JNum(base.hull.drag) * m;
  s.hull := hull;

  // Its own 3D model, gear and eye point, if its files give a model.
  var own := Truthy(fg) and Truthy(fg.model);
  if own then ownGeometry(s, base, j, fg, folder, massHalf, m, span);

  // What it is called and where it comes from.
  s.name := title;
  s.keys := Arr(['fg:' + folder.ToLower]);
  var what := '';
  var desc := JStr(OrElse(j.description, ''));
  if (desc <> '') and (Length(desc) <= 90) then
  begin
    asm @what = (@desc).replace(/\.+$/, '') + '. '; end;
  end;
  var drawn: String;
  if own then drawn := 'mit seinem eigenen FlightGear-3D-Modell' else drawn := 'gezeichnet als ' + JStr(base.name);
  s.blurb := what + kind + ', ' + fx(massHalf / 1000, 1) + ' t, ' + powerS + '. ' + JStr(j.source) + '-Flugmodell an unseres angepasst; ' + drawn + '.';
  // the model and cockpit it is drawn with (main KITS)
  s.fgBase := baseKey;
  var origin := 'jsb';
  if JStr(j.source) = 'YASim' then origin := 'yasim';
  var lic: Variant := '';
  if Truthy(j.license) then lic := OrElse(j.license[0], j.license[1]);
  s.fg := O(['folder', folder, 'name', title, 'origin', origin, 'author', j.author, 'license', lic]);
  summary.vmaxKt := Min(vmax, JNum(s.vne)) / KT;

  var notes := NewArr;
  notes.push(JStr(j.source) + '-Flugmodell an unseres angepasst, Basis ' + JStr(base.name));
  notes.push(kind + ', ' + thousands(massHalf) + ' kg (halb getankt), Spannweite ' + f1(span) + ' m, Flügel ' + f1(area) + ' m², ' + powerS);
  notes.push('Überziehgeschwindigkeit ' + JStr(MathRound(vs / KT)) + ' kt (mit Klappen ' + JStr(MathRound(vsF / KT)) + ' kt), Höchstgeschwindigkeit etwa ' + JStr(MathRound(JNum(summary.vmaxKt)))
    + ' kt, Vne ' + JStr(MathRound(JNum(s.vne) / KT)) + ' kt');
  var cd0s: String;
  var cd0v := JNum(a.cd0);
  asm @cd0s = (@cd0v).toFixed(3).replace('.', ','); end;
  notes.push('Auftrieb CL0 ' + f2(JNum(a.cl0)) + ', Anstieg ' + f2(JNum(a.clA)) + ' pro Radiant, CL max ' + f2(JNum(a.clMax)) + ' bei ' + JStr(MathRound(JNum(a.stallAlpha) / D2R)) + '°; Widerstand CD0 ' + cd0s);
  if own then notes.push('Eigenes 3D-Modell und Fahrwerk; Instrumente und Klang bleiben die der ' + JStr(base.name))
  else notes.push('Cockpit, Instrumente, Klang und 3D-Modell bleiben die der ' + JStr(base.name));
  var miss: Variant;
  var mset := a.missing;
  asm @miss = [...(@mset)].filter(Boolean); end;
  if ArrLen(miss) > 0 then
  begin
    var en := 'en';
    if ArrLen(miss) = 1 then en := '';
    var more := '';
    if ArrLen(miss) > 4 then more := ', …';
    notes.push(IntToStr(ArrLen(miss)) + ' Eigenschaft' + en + ' der Datei als 0 gelesen (' + JStr(miss.slice(0, 4).join(', ')) + more + ')');
  end;
  result := O(['ok', true, 'base', baseKey, 'spec', s, 'notes', notes, 'summary', summary]);
end;

procedure ownGeometry(s, base, j, fg: Variant; const folder: String; mass, m, span: Float);
var
  cg: Variant;

  // structural frame (x aft, y right, z up; feet) to ours (x right, y up, z aft; metres from the CG)
  function body(p: Variant): TVec;
  begin
    result := [(JNum(p[1]) - JNum(cg[1])) * FT, (JNum(p[2]) - JNum(cg[2])) * FT, (JNum(p[0]) - JNum(cg[0])) * FT];
  end;

begin
  // (the stand-in's controls belong to its cockpit, not this model)
  s.hotspots := NewArr;
  cg := OrElse(j.cg, Arr([0, 0, 0]));
  var origin := body(OrElse(j.vrp, Arr([0, 0, 0])));
  var k := clamp(span / JNum(base.b), 0.2, 8);
  var eyeOk := Truthy(fg.eye) and IsFiniteJS(fg.eye[0]) and IsFiniteJS(fg.eye[1]) and IsFiniteJS(fg.eye[2]);
  if eyeOk then s.eye := V3(JNum(fg.eye[0]) + origin[0], JNum(fg.eye[1]) + origin[1], JNum(fg.eye[2]) + origin[2])
  else if Truthy(j.eye) then s.eye := body(j.eye)
  else s.eye := V3(JNum(base.eye[0]) * k, JNum(base.eye[1]) * k, JNum(base.eye[2]) * k);
  var sc := function (p: Variant): Variant begin result := V3(JNum(p[0]) * k, JNum(p[1]) * k, JNum(p[2]) * k); end;
  var cs := NewArr;
  for var i := 0 to ArrLen(base.contacts) - 1 do cs.push(Arr([sc(base.contacts[i][0]), base.contacts[i][1]]));
  s.contacts := cs;
  var tp := NewArr;
  for var i := 0 to ArrLen(base.tailPts) - 1 do tp.push(sc(base.tailPts[i]));
  s.tailPts := tp;
  var hd := NewArr;
  for var i := 0 to ArrLen(base.hard) - 1 do hd.push(sc(base.hard[i]));
  s.hard := hd;
  s.camDist := JNum(base.camDist) * clamp(k, 0.4, 4);
  s.shadowR := JNum(base.shadowR) * clamp(k, 0.4, 4);

  var bogeys := NewArr;
  if Truthy(j.contacts) then
    for var i := 0 to ArrLen(j.contacts) - 1 do if Truthy(j.contacts[i].bogey) and (ArrLen(bogeys) < MAX_GEAR) then bogeys.push(j.contacts[i]);
  var travel := NewArr;
  if (ArrLen(bogeys) >= 2) and (ArrLen(base.gear) > 0) then
  begin
    var noseT: Variant := JNull; var mainT: Variant := JNull;
    for var i := 0 to ArrLen(base.gear) - 1 do if not Truthy(noseT) and (JNum(base.gear[i].steer) > 0) then noseT := base.gear[i];
    if not Truthy(noseT) then noseT := base.gear[0];
    for var i := 0 to ArrLen(base.gear) - 1 do if not Truthy(mainT) and (JNum(base.gear[i].steer) = 0) then mainT := base.gear[i];
    if not Truthy(mainT) then mainT := base.gear[ArrLen(base.gear) - 1];
    var n := ArrLen(bogeys);
    var size: Float;
    asm @size = Math.cbrt(@m); end;
    var fwd := Inf;
    for var i := 0 to n - 1 do fwd := Min(fwd, body(bogeys[i].at)[2]);
    var gear := NewArr;
    for var i := 0 to n - 1 do
    begin
      var c := bogeys[i];
      var at := body(c.at);
      var steer := Abs(JNum(c.maxSteer)) > 0.5;
      var t := mainT;
      if steer then t := noseT;
      var l := cloneSpec(t);
      l.at := at;
      // the flight model's spring and damper (lbs/ft, lbs/ft/s), else the stand-in's scaled
      var kk := JNum(c.spring) * 14.5939; var cc := JNum(c.damping) * 14.5939;
      if kk > 0 then l.k := kk else l.k := JNum(t.k) * m;
      if cc > 0 then l.c := cc else l.c := JNum(t.c) * m;
      var load := (mass * 9.81) / n;
      l.travel := clamp(Max(JNum(t.travel) * size, (2.5 * load) / JNum(l.k)), 0.05, 0.8);
      l.nfMax := Max(JNum(t.nfMax) * m, JNum(l.k) * JNum(l.travel) * 1.5);
      l.sideK := JNum(t.sideK) * m;
      l.rollK := JNum(t.rollK) * m;
      l.brakeK := JNum(t.brakeK) * m;
      l.wheelR := clamp(JNum(t.wheelR) * size, 0.1, 0.7);
      if steer then l.steer := 1 else l.steer := 0;
      l.brakes := Truthy(c.brakes);
      var mid := Abs(at[0]) <= 0.2;
      if mid and (Abs(at[2] - fwd) < 0.3) then l.name := 'NOSE GEAR'
      else if mid and steer then l.name := 'TAIL GEAR'
      else if at[0] < -0.2 then l.name := 'LEFT MAIN GEAR'
      else if at[0] > 0.2 then l.name := 'RIGHT MAIN GEAR'
      else l.name := 'CENTRE GEAR';
      travel.push(l.travel);
      gear.push(l);
    end;
    s.gear := gear;
    // Skids it stands or leans on: legs without a wheel that slide. Not bumpers well above the wheels.
    var lowY := Inf;
    for var i := 0 to ArrLen(gear) - 1 do lowY := Min(lowY, JNum(gear[i].at[1]));
    var skids := NewArr;
    for var i := 0 to ArrLen(j.contacts) - 1 do
      if not Truthy(j.contacts[i].bogey) then
      begin
        var at := body(j.contacts[i].at);
        if at[1] < lowY + 0.4 then skids.push(Variant(at));
      end;
    var room := MAX_GEAR - ArrLen(gear);
    for var i := 0 to Min(ArrLen(skids), Max(room, 0)) - 1 do
    begin
      var at := skids[i];
      var l := cloneSpec(mainT);
      l.at := at;
      var load := (mass * 9.81) / n;
      l.k := JNum(mainT.k) * m;
      l.c := JNum(mainT.c) * m;
      l.travel := clamp(Max(JNum(mainT.travel) * size * 0.5, (2.5 * load) / JNum(l.k)), 0.03, 0.4);
      l.nfMax := Max(JNum(mainT.nfMax) * m, JNum(l.k) * JNum(l.travel) * 1.5);
      l.sideK := JNum(mainT.sideK) * m;
      l.rollK := JNum(mainT.rollK) * m;
      l.brakeK := JNum(mainT.brakeK) * m;
      l.wheelR := 0.05;
      // (wood or steel on the ground: it slides, it does not roll)
      l.rollMu := 0.25;
      l.steer := 0;
      l.brakes := false;
      if Abs(JNum(at[0])) > 0.15 * span then
      begin
        if JNum(at[0]) < 0 then l.name := 'LEFT WING SKID' else l.name := 'RIGHT WING SKID';
      end
      else if JNum(at[2]) < 0 then l.name := 'NOSE SKID'
      else l.name := 'TAIL SKID';
      travel.push(l.travel);
      s.gear.push(l);
    end;
    var retr := false;
    for var i := 0 to n - 1 do if Truthy(bogeys[i].retractable) then retr := true;
    if retr then s.gearRate := Max(JNum(base.gearRate), RT(1) / 6) else s.gearRate := 0;
  end;
  s.fgModel := O(['folder', folder, 'model', fg.model, 'origin', origin, 'eye', s.eye, 'steerMax', s.steerMax, 'travel', travel, 'span', span]);
end;

// ------------------------------------------------------------------ reading

function tryGet(get, paths: Variant): Variant;
var
  run: function(i: Integer): Variant;
begin
  run := function (i: Integer): Variant
    begin
      if i >= ArrLen(paths) then exit(Resolved(Arr([JNull, JNull])));
      var p := paths[i];
      if not Truthy(p) then exit(run(i + 1));
      result := callGet(get, p).then(function (t: Variant): Variant
        begin
          if not IsNullish(t) then result := Arr([p, t]) else result := run(i + 1);
        end);
    end;
  result := run(0);
end;

function mkPart(const kind: String; extra: Variant): Variant;
begin
  var base := O(['kind', kind, 'hp', 0, 'mil', 0, 'max', 0, 'augmented', false]);
  asm @result = { ...(@base), ...(@extra) }; end;
end;

function readYasim(xml: String; aset: Variant; const folder: String): Variant;
begin
  var y: Variant;
  try
    y := parseYasim(xml);
  except
    on e: Exception do fitFail('Unser Leser kann die YASim-Datei nicht lesen: ' + ErrText(e));
  end;
  for var i := 0 to ArrLen(y.engines) - 1 do
    if JStr(y.engines[i].kind) = 'rotor' then fitFail('Es fliegt mit Rotoren (Hubschrauber oder Tragschrauber): Rotoren sind noch nicht fliegbar');
  var parts := NewArr;
  for var i := 0 to ArrLen(y.engines) - 1 do
  begin
    var e := y.engines[i];
    if JStr(e.kind) = 'prop' then
    begin
      var k := 'piston_engine';
      if Truthy(e.turbine) then k := 'turboprop_engine';
      parts.push(Arr([mkPart(k, O(['hp', e.hp])), mkPart('propeller', O(['radiusM', OrElse(e.radiusM, 0)]))]));
    end
    else parts.push(Arr([mkPart('turbine_engine', O(['mil', e.thrust, 'max', Max(JNum(e.afterburner), JNum(e.thrust)), 'augmented', JNum(e.afterburner) > JNum(e.thrust)])), mkPart('nozzle', NewObj)]));
  end;
  var j: Variant;
  try
    j := yasimToJsbsim(y, folder);
  except
    on e: Exception do fitFail(ErrText(e));
  end;
  j.author := squash(OrElse(aset.author, ''));
  j.description := squash(OrElse(aset.description, ''));
  result := O(['j', j, 'parts', parts]);
end;

function fitAircraft(get, aset, opts: Variant): Variant;
begin
  if not Truthy(opts) then opts := NewObj;
  var available := Coalesce(opts.available, AVAILABLE);
  var folder := JStr(Coalesce(opts.folder, Coalesce(aset.folder, Coalesce(aset.id, ''))));
  var name: String;
  if not IsNullish(opts.name) then name := JStr(opts.name)
  else if Truthy(aset.name) and (JStr(aset.name) <> JStr(aset.id)) then name := JStr(aset.name)
  else name := '';
  var fgOpt: Variant := JNull;
  if Truthy(aset.model) then fgOpt := O(['model', aset.model, 'eye', aset.eye]);
  var fitOpts := O(['folder', folder, 'name', name, 'available', available, 'fg', fgOpt]);
  var fail := function (e: Variant): Variant
    begin
      if isFitError(e) then exit(O(['ok', false, 'why', e.message]));
      var msg: Variant;
      asm @msg = ((@e) && (@e).message) || (@e); end;
      result := O(['ok', false, 'why', 'Fehler beim Anpassen: ' + JStr(msg)]);
    end;
  var failV: Variant;
  asm @failV = @fail; end;
  result := Resolved(JNull).then(function (x: Variant): Variant
    begin
      if not Truthy(aset.aero) then fitFail('Die -set.xml nennt keine Flugmodell-Datei');
      var aero := JStr(aset.aero);
      var main := relPath('', aero + '.xml', folder);
      var paths := Arr([main, 'FDM/' + aero + '.xml', 'JSBSim/' + aero + '.xml', 'YASim/' + aero + '.xml']);
      var fdm := JStr(aset.fdm);
      if fdm = 'jsb' then
      begin
        result := tryGet(get, paths).then(function (fx2: Variant): Variant
          begin
            var fileName := fx2[0]; var xml := fx2[1];
            if not Truthy(xml) then fitFail('Die JSBSim-Datei ' + aero + '.xml ist nicht lesbar');
            var fs: Variant := fileName;
            var dir := '';
            if Truthy(fs.includes('/')) then dir := JStr(fs.slice(0, Integer(fs.lastIndexOf('/')) + 1));
            result := parseJsbsim(JStr(xml), dir, get).catch(function (e: Variant): Variant
              begin
                var msg: Variant;
                asm @msg = (@e) && (@e).message; end;
                fitFail('Unser Leser kann die JSBSim-Datei nicht lesen: ' + JStr(msg));
              end).then(function (j: Variant): Variant
              begin
                // its engines: the aircraft's own Engines/, else engine/
                var partOf := function (n: Variant): Variant
                  begin
                    if not Truthy(n) then exit(Resolved(JNull));
                    var ps := Arr(['Engines/' + JStr(n) + '.xml', 'engine/' + JStr(n) + '.xml', '']);
                    if dir <> '' then ps[2] := dir + 'Engines/' + JStr(n) + '.xml';
                    result := tryGet(get, ps).then(function (r: Variant): Variant
                      begin
                        var t := r[1];
                        if not Truthy(t) then exit(JNull);
                        try
                          result := readPart(JStr(t));
                        except
                          result := JNull;
                        end;
                      end);
                  end;
                var parts := NewArr;
                result := pSeq(ArrLen(j.engines), function (i: Integer): Variant
                  begin
                    var et := j.engines[i];
                    var pair := NewArr;
                    result := partOf(et[0]).then(function (a: Variant): Variant
                      begin
                        pair.push(a);
                        result := partOf(et[1]);
                      end).then(function (b: Variant): Variant
                      begin
                        pair.push(b);
                        parts.push(pair);
                        result := Undefined;
                      end);
                  end).then(lambda (z: Variant): Variant => fit(j, parts, fitOpts));
              end);
          end);
      end
      else if fdm = 'yasim' then
      begin
        result := tryGet(get, paths).then(function (fx2: Variant): Variant
          begin
            var xml := fx2[1];
            if not Truthy(xml) then fitFail('Die YASim-Datei ' + aero + '.xml ist nicht lesbar');
            var r := readYasim(JStr(xml), aset, folder);
            result := fit(r.j, r.parts, fitOpts);
          end);
      end
      else if fdm <> '' then fitFail('Es fliegt mit FlightGears Flugmodell „' + fdm + '“: nur JSBSim- und YASim-Flugzeuge sind fliegbar')
      else fitFail('Seine Dateien nennen kein Flugmodell');
    end).catch(failV);
end;

end.
