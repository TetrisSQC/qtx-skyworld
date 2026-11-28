unit sw.fg.jsbsim;

// 1:1 port of NativeJS/src/fg/jsbsim.js
// A reader for JSBSim aircraft files (port of the parts of src/jsbsim.rs that
// the fit in hangar.rs needs): metrics, mass and inertia, control surface
// travel and flap travel, tanks and engines, ground contacts, and the
// aerodynamic functions, evaluated as JSBSim does: each axis (LIFT, DRAG, SIDE
// in pounds; ROLL, PITCH, YAW in foot-pounds) is the sum of its functions, a
// function a tree of operations over properties. A property the state lacks
// reads 0 and is listed (Rust `Props::get`).
//
// Units stay imperial, as in the file; sw.fg.fit turns them into SI. Files are read
// through `get(path)` (sw.fg.import callGet). The aircraft, its functions and tables are
// JS objects as in the original (fit and the tests read them).
//
// left out: `compare` (the text report of `--jsbsim-compare`).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.fg.xml, sw.fg.import;

type
  // Rust `Props`: the properties of a state, and the names asked for that it lacked.
  TProps = class
  public
    values, missing: Variant;
    constructor Create;
    procedure setP(const k: String; v: Float);   // JS set
    function getP(const k: String): Float;      // JS get
  end;

// Rust `num`: a strict number, or null.
function num(s: Variant): Variant;
// Rust `squash`: on one line, runs of white space as single spaces.
function squash(s: Variant): String;
// every element below n (and n itself), in document order
function descendants(n: TXml): TXmlArray;
// Rust `parse_func`: an operation tree (JS objects). Throws on an operation it does not know.
function parseFunc(n: TXml): Variant;
// Rust `parse_table`
function parseTable(n: TXml): Variant;
// Rust `interp`: linear interpolation in a table, held at its ends.
function interp(xs, ys: Variant; x: Float): Float;
// Rust `eval`: a function's value for the properties in p.
function evalFunc(f: Variant; p: TProps): Float;
// Rust `Aircraft::default`
function emptyAircraft: Variant;
// Rust `Aircraft::parse` (a promise): a JSBSim aircraft from its file's text.
function parseJsbsim(xml: String; const dir: String; get: Variant): Variant;
// Rust `Aircraft::set_polar`
procedure setPolar(a, pol: Variant);
// Rust `Aircraft::forces`: {lift, drag, side, roll, pitch, yaw}
function forces(a: Variant; p: TProps): Variant;
// Rust `Aircraft::state`: a steady state as properties.
function state(a: Variant; kt, alphaDeg, betaDeg, rho: Float; const pqr: TVec; flapsDeg, flapsMax, elevator, aileron, rudder: Float): TProps;
// Rust `Aircraft::coefficients`: [CL, CD, CY, Cl, Cm, Cn]
function coefficients(a: Variant; p: TProps): TFloatArray;
// hangar.rs `read_part`: { kind, hp, mil, max, augmented }
function readPart(xml: String): Variant;

implementation

function num(s: Variant): Variant;
begin
  asm
    {
    const sv = @s;
    if (sv === null || sv === undefined) @result = null;
    else {
      const t = String(sv).trim();
      if (!t || /^0x/i.test(t)) @result = null;
      else {
        const v = Number(t);
        @result = Number.isNaN(v) && !/^nan$/i.test(t) ? null : v;
      }
    }
    }
  end;
end;

function squash(s: Variant): String;
begin
  asm @result = String((@s) || '').split(/\s+/).filter(Boolean).join(' '); end;
end;

function text(n: TXml): String;
begin
  if Assigned(n) then result := Variant(n.text).trim() else result := '';
end;

function descendants(n: TXml): TXmlArray;
var
  &out: TXmlArray;
  procedure walk(e: TXml);
  begin
    &out.Add(e);
    for var c in e.children do walk(c);
  end;
begin
  &out := [];
  if Assigned(n) then walk(n);
  result := &out;
end;

function numOr(v: Variant; d: Float): Float;
begin
  var x := num(v);
  if IsNullish(x) then result := d else result := JNum(x);
end;

// Rust `imperial`: a length, area, mass or inertia in the file's unit, to ft, ft², lbs or slug ft² (or null)
function imperial(n: TXml): Variant;
begin
  if not Assigned(n) then exit(JNull);
  var v := num(text(n));
  if IsNullish(v) then exit(JNull);
  var x := JNum(v);
  var u := JStr(OrElse(n.attrs.&unit, '')).ToUpper;
  if u = 'M' then result := x / 0.3048
  else if u = 'IN' then result := x / 12.0
  else if u = 'M2' then result := x / 0.092903
  else if u = 'KG' then result := x / 0.453592
  else if u = 'KG*M2' then result := x / 1.35582
  else result := x;
end;

function impOr(n: TXml; d: Float): Float;
begin
  var v := imperial(n);
  if IsNullish(v) then result := d else result := JNum(v);
end;

// Rust `location`: a `<location>` in feet (inches unless stated).
function location(n: TXml): TVec;
begin
  var u := JStr(OrElse(n.attrs.&unit, 'IN')).ToUpper;
  var k: Float;
  if u = 'M' then k := RT(1) / 0.3048 else if u = 'FT' then k := 1 else k := RT(1) / 12;
  result := [numOr(text(child(n, 'x')), 0) * k, numOr(text(child(n, 'y')), 0) * k, numOr(text(child(n, 'z')), 0) * k];
end;

// Rust `prop_ref`: a property name, negated when written "-name": [name, neg]
function propRef(s: String): Variant;
begin
  asm
    {
    const t = (@s).trim();
    @result = t.startsWith('-') ? [t.slice(1).trim(), true] : [t, false];
    }
  end;
end;

// f64::min / f64::max: NaN loses
function fmin(a, b: Float): Float;
begin
  asm @result = Number.isNaN(@a) ? (@b) : Number.isNaN(@b) ? (@a) : Math.min(@a, @b); end;
end;
function fmax(a, b: Float): Float;
begin
  asm @result = Number.isNaN(@a) ? (@b) : Number.isNaN(@b) ? (@a) : Math.max(@a, @b); end;
end;

{ TProps }

constructor TProps.Create;
begin
  values := NewMap;
  missing := NewSet;
end;

procedure TProps.setP(const k: String; v: Float);
begin
  values.set(k, v);
end;

function TProps.getP(const k: String): Float;
begin
  var v := values.get(k);
  if IsUndef(v) then
  begin
    missing.add(k);
    exit(0);
  end;
  result := JNum(v);
end;

// ---------------------------------------------------------------- functions

function isOneOf(const s: String; const list: array of String): Boolean;
begin
  for var x in list do if x = s then exit(true);
  result := false;
end;

function parseFunc(n: TXml): Variant;
  function args: Variant;
  begin
    result := NewArr;
    for var c in n.children do if c.tag <> 'description' then result.push(parseFunc(c));
  end;
  function one: Variant;
  begin
    var a := args;
    if ArrLen(a) = 0 then JSThrow('<' + n.tag + '> without an argument');
    result := a[0];
  end;
begin
  var tag := n.tag;
  if (tag = 'value') or (tag = 'v') then
  begin
    var v := num(text(n));
    if IsNullish(v) then JSThrow('bad <value> ' + JsonStringify(text(n)));
    exit(O(['op', 'value', 'v', v]));
  end;
  if (tag = 'property') or (tag = 'p') then
  begin
    var pr := propRef(text(n));
    exit(O(['op', 'prop', 'k', pr[0], 'neg', pr[1]]));
  end;
  if isOneOf(tag, ['product', 'sum', 'difference', 'quotient', 'pow', 'min', 'max', 'ifthen']) then exit(O(['op', tag, 'args', args]));
  if isOneOf(tag, ['abs', 'sin', 'cos', 'tan', 'sqrt']) then exit(O(['op', tag, 'args', Arr([one])]));
  if isOneOf(tag, ['lt', 'le', 'gt', 'ge', 'eq', 'nt']) then exit(O(['op', 'cmp', 'cmp', tag, 'args', args]));
  if isOneOf(tag, ['atan2', 'atan', 'asin', 'acos', 'exp', 'ln', 'log2', 'log10', 'floor', 'ceil', 'sign', 'toradians', 'todegrees', 'not', 'integer', 'fraction', 'and', 'or', 'avg', 'mod', 'fmod', 'switch', 'interpolate1d']) then
    exit(O(['op', 'op', 'name', tag, 'args', args]));
  // noise: at rest
  if (tag = 'random') or (tag = 'urandom') then exit(O(['op', 'value', 'v', 0]));
  if tag = 'table' then exit(O(['op', 'table', 't', parseTable(n)]));
  // a function written inside another: its single operation
  if tag = 'function' then exit(one);
  JSThrow('unsupported operation <' + tag + '>');
end;

function tableLines(d: TXml): Variant;
begin
  var t := d.text;
  asm
    {
    @result = (@t).split(/\r?\n/).map((l) => l.split(/\s+/).filter(Boolean)).filter((r) => r.length);
    }
  end;
  // (each a number, or the table is bad)
  for var i := 0 to ArrLen(result) - 1 do
    for var k := 0 to ArrLen(result[i]) - 1 do
    begin
      var v := num(result[i][k]);
      if IsNullish(v) then JSThrow('bad number ' + JsonStringify(result[i][k]) + ' in a table');
      result[i][k] := v;
    end;
end;

function parseTable(n: TXml): Variant;
begin
  var vars := Arr([Arr(['', false]), Arr(['', false]), Arr(['', false])]);
  var nvars := 0;
  for var v in childrenOf(n, 'independentVar') do
  begin
    var l := JStr(Coalesce(v.attrs.lookup, 'row'));
    var k := 0;
    if l = 'column' then k := 1 else if l = 'table' then k := 2;
    vars[k] := propRef(text(v));
    nvars := Max(nvars, k + 1);
  end;
  vars := vars.slice(0, Max(nvars, 1));
  var datas := childrenOf(n, 'tableData');
  if datas.Length = 0 then JSThrow('<table> without <tableData>');
  var t := O(['vars', vars, 'rows', NewArr, 'cols', NewArr, 'data', NewArr, 'breaks', NewArr]);
  // (only a table of three variables has several; any extra after the first is left out)
  var nData := 1;
  if nvars >= 3 then nData := datas.Length;
  for var di := 0 to Min(nData, datas.Length) - 1 do
  begin
    var d := datas[di];
    var l := tableLines(d);
    if nvars <= 1 then
    begin
      // x y pairs (several to a line allowed)
      var flat := l.flat();
      if (ArrLen(flat) < 2) or (ArrLen(flat) mod 2 <> 0) then JSThrow('a 1D table needs x y pairs');
      var rows := NewArr; var ys := NewArr;
      for var i := 0 to ArrLen(flat) - 1 do
        if i mod 2 = 0 then rows.push(flat[i]) else ys.push(Arr([flat[i]]));
      t.rows := rows;
      t.data.push(ys);
    end
    else
    begin
      // the first line is the column break points, then a row each: key, values
      if ArrLen(l) = 0 then JSThrow('an empty 2D table');
      var head := l[0];
      t.cols := head.slice();
      var rows := NewArr; var tab := NewArr;
      for var i := 1 to ArrLen(l) - 1 do
      begin
        var r := l[i];
        rows.push(r[0]);
        if ArrLen(r) <> ArrLen(t.cols) + 1 then JSThrow('a table row has ' + IntToStr(ArrLen(r) - 1) + ' values for ' + IntToStr(ArrLen(t.cols)) + ' columns');
        tab.push(r.slice(1));
      end;
      t.rows := rows;
      t.data.push(tab);
      if not IsUndef(d.attrs.breakPoint) then
      begin
        var b := num(d.attrs.breakPoint);
        if IsNullish(b) then JSThrow('bad breakPoint');
        t.breaks.push(b);
      end;
    end;
  end;
  result := t;
end;

function interp(xs, ys: Variant; x: Float): Float;
begin
  var n := Min(ArrLen(xs), ArrLen(ys));
  if n = 0 then exit(0);
  if n = 1 then exit(JNum(ys[0]));
  if x <= JNum(xs[0]) then exit(JNum(ys[0]));
  if x >= JNum(xs[n - 1]) then exit(JNum(ys[n - 1]));
  var i := 0;
  for var k := 0 to n - 2 do
    if (x >= JNum(xs[k])) and (x <= JNum(xs[k + 1])) then
    begin
      i := k;
      break;
    end;
  var t := (x - JNum(xs[i])) / Max(JNum(xs[i + 1]) - JNum(xs[i]), 1e-12);
  result := JNum(ys[i]) + (JNum(ys[i + 1]) - JNum(ys[i])) * t;
end;

function table2(rows, cols, data: Variant; r, c: Float): Float;
begin
  var col := NewArr;
  for var i := 0 to ArrLen(data) - 1 do col.push(interp(cols, data[i], c));
  result := interp(rows, col, r);
end;

function argAt(x: TFloatArray; i: Integer; d: Float): Float;
begin
  if i < x.Length then result := x[i] else result := d;
end;

function evalFunc(f: Variant; p: TProps): Float;
var
  op: String;
  function all: TFloatArray;
  begin
    result := [];
    for var i := 0 to ArrLen(f.args) - 1 do result.Add(evalFunc(f.args[i], p));
  end;
begin
  op := JStr(f.op);
  if op = 'value' then exit(JNum(f.v));
  if op = 'prop' then
  begin
    var v := p.getP(JStr(f.k));
    if Truthy(f.neg) then exit(-v) else exit(v);
  end;
  if op = 'product' then
  begin
    var r: Float := 1;
    for var v in all do r := r * v;
    exit(r);
  end;
  if op = 'sum' then
  begin
    var r: Float := 0;
    for var v in all do r := r + v;
    exit(r);
  end;
  if op = 'difference' then
  begin
    var x := all;
    var s: Float := 0;
    for var i := 1 to x.Length - 1 do s := s + x[i];
    exit(argAt(x, 0, 0) - s);
  end;
  if op = 'quotient' then
  begin
    var x := all;
    var a := argAt(x, 0, 0); var b := argAt(x, 1, 1);
    if b = 0 then exit(0) else exit(a / b);
  end;
  if op = 'pow' then
  begin
    var x := all;
    exit(Pow(argAt(x, 0, 0), argAt(x, 1, 1)));
  end;
  if op = 'abs' then exit(Abs(evalFunc(f.args[0], p)));
  if op = 'sin' then exit(Sin(evalFunc(f.args[0], p)));
  if op = 'cos' then exit(Cos(evalFunc(f.args[0], p)));
  if op = 'tan' then exit(Tan(evalFunc(f.args[0], p)));
  if op = 'sqrt' then exit(Sqrt(fmax(evalFunc(f.args[0], p), 0)));
  if op = 'min' then
  begin
    var r := Inf;
    for var v in all do r := fmin(r, v);
    exit(r);
  end;
  if op = 'max' then
  begin
    var r := -Inf;
    for var v in all do r := fmax(r, v);
    exit(r);
  end;
  if op = 'cmp' then
  begin
    var x := all;
    var a := argAt(x, 0, 0); var b := argAt(x, 1, 0);
    var c := JStr(f.cmp);
    var t: Boolean;
    if c = 'lt' then t := a < b
    else if c = 'le' then t := a <= b
    else if c = 'gt' then t := a > b
    else if c = 'ge' then t := a >= b
    else if c = 'eq' then t := a = b
    else t := a <> b;
    if t then exit(1) else exit(0);
  end;
  if op = 'ifthen' then
  begin
    var x := all;
    if argAt(x, 0, 0) <> 0 then exit(argAt(x, 1, 0)) else exit(argAt(x, 2, 0));
  end;
  if op = 'op' then
  begin
    var x := all;
    var a := argAt(x, 0, 0); var b := argAt(x, 1, 0);
    var name := JStr(f.name);
    var r: Float;
    asm
      {
      const aa = @a, bb = @b, xx = @x;
      switch (@name) {
        case 'atan2': @r = Math.atan2(aa, bb); break;
        case 'atan': @r = Math.atan(aa); break;
        case 'asin': @r = Math.asin(Math.min(Math.max(aa, -1), 1)); break;
        case 'acos': @r = Math.acos(Math.min(Math.max(aa, -1), 1)); break;
        case 'exp': @r = Math.exp(aa); break;
        case 'ln': @r = aa > 0 ? Math.log(aa) : 0; break;
        case 'log2': @r = aa > 0 ? Math.log2(aa) : 0; break;
        case 'log10': @r = aa > 0 ? Math.log10(aa) : 0; break;
        case 'floor': @r = Math.floor(aa); break;
        case 'ceil': @r = Math.ceil(aa); break;
        case 'sign': @r = aa < 0 ? -1 : 1; break;
        case 'toradians': @r = (aa * Math.PI) / 180; break;
        case 'todegrees': @r = (aa * 180) / Math.PI; break;
        case 'not': @r = aa === 0 ? 1 : 0; break;
        case 'integer': @r = Math.trunc(aa); break;
        case 'fraction': @r = aa - Math.trunc(aa); break;
        case 'and': @r = xx.every((v) => v !== 0) ? 1 : 0; break;
        case 'or': @r = xx.some((v) => v !== 0) ? 1 : 0; break;
        case 'avg': @r = xx.length ? xx.reduce((s, v) => s + v, 0) / xx.length : 0; break;
        case 'mod':
        case 'fmod': @r = bb !== 0 ? aa % bb : 0; break;
        case 'switch': {
          const i = Number.isNaN(aa) ? 0 : Math.floor(Math.max(aa, 0));
          @r = xx[1 + i] ?? 0;
          break;
        }
        default: @r = 0;
      }
      }
    end;
    if name = 'interpolate1d' then
    begin
      // index, then x y pairs
      var xs := NewArr; var ys := NewArr;
      var k := 1;
      while k + 1 < x.Length do
      begin
        xs.push(x[k]);
        ys.push(x[k + 1]);
        k := k + 2;
      end;
      exit(interp(xs, ys, a));
    end;
    exit(r);
  end;
  if op = 'table' then
  begin
    var t := f.t;
    var nv := ArrLen(t.vars);
    var vv := function (k: Integer): Float
      begin
        var e := t.vars[Min(k, nv - 1)];
        var x := p.getP(JStr(e[0]));
        if Truthy(e[1]) then result := -x else result := x;
      end;
    var r := vv(0);
    if nv = 1 then
    begin
      var col := NewArr;
      for var i := 0 to ArrLen(t.data[0]) - 1 do col.push(t.data[0][i][0]);
      exit(interp(t.rows, col, r));
    end;
    if nv = 2 then exit(table2(t.rows, t.cols, t.data[0], r, vv(1)));
    var c := vv(1); var z := vv(2);
    var col := NewArr;
    for var i := 0 to ArrLen(t.data) - 1 do col.push(table2(t.rows, t.cols, t.data[i], r, c));
    exit(interp(t.breaks, col, z));
  end;
  result := 0;
end;

// ---------------------------------------------------------------- the aircraft

function emptyAircraft: Variant;
begin
  asm
    {
    @result = {
      name: '', source: 'JSBSim', wingAreaFt2: 0, spanFt: 0, chordFt: 0, inertia: [0, 0, 0], weightLbs: 0, travel: new Map(), emptyLbs: 0, pointsLbs: 0, fuelLbs: 0,
      fuelCapLbs: 0, flapsMaxDeg: null, engines: [], author: '', description: '', license: null, notes: '', functions: [], axes: [], cg: null, vrp: null, eye: null, contacts: [],
    };
    }
  end;
end;

// Rust `section`: the file a section's `file` attribute names (a promise of {text, path} or null)
function section(get: Variant; const dir: String; n: TXml): Variant;
var
  run: function(i: Integer): Variant;
  dirs: array of String;
begin
  var f := n.attrs.&file;
  if IsUndef(f) then exit(Resolved(JNull));
  dirs := [dir, dir + 'Systems/'];
  run := function (i: Integer): Variant
    begin
      if i >= dirs.Length then
      begin
        if isOneOf(n.tag, ['metrics', 'mass_balance', 'aerodynamics', 'propulsion']) then JSThrow(n.tag + ': ' + JStr(f) + ' nicht gefunden');
        exit(Resolved(JNull));
      end;
      var p := normPath(dirs[i] + JStr(f));
      if IsNullish(p) then exit(run(i + 1));
      var ps := JStr(p);
      var ext: Boolean;
      asm @ext = /\.[^./]+$/.test((@ps).split('/').pop()); end;
      if not ext then ps := ps + '.xml';
      result := callGet(get, ps).then(function (s: Variant): Variant
        begin
          if not IsNullish(s) then result := O(['text', s, 'path', ps]) else result := run(i + 1);
        end);
    end;
  result := Resolved(JNull).then(lambda (x: Variant): Variant => run(0));
end;

const
  // square-law dampers linearised at a typical 5 ft/s touchdown compression rate
  V_REF_FT_S = 5.0;

function perFt(e: TXml): Float;
begin
  if not Assigned(e) then exit(0);
  var x := numOr(text(e), 0);
  var u := JStr(OrElse(e.attrs.&unit, '')).ToUpper;
  var square := JStr(OrElse(e.attrs.&type, '')).ToUpper = 'SQUARE';
  if (u = 'N/M') or (u = 'N/M/SEC') or (u = 'N/M/S') then
  begin
    var lin := (x * 0.3048) / 4.44822;
    if square then exit(lin * 0.3048 * V_REF_FT_S) else exit(lin);
  end;
  if (u = 'N/M2/SEC2') or (u = 'N/M2/S2') or (u = 'N/(M/S)2') then
  begin
    var c := RT(0.3048);
    c := (c * 0.3048) / 4.44822;
    exit(x * c * V_REF_FT_S);
  end;
  if (u = 'LBS/IN') or (u = 'LBS/IN/SEC') then
  begin
    var lin := x * 12.0;
    if square then exit(lin * 12.0 * V_REF_FT_S) else exit(lin);
  end;
  if u = 'LBS/IN2/SEC2' then exit(x * 144.0 * V_REF_FT_S);
  if (u = 'LBS/FT2/SEC2') or (u = 'LBS/(FT/SEC)2') then exit(x * V_REF_FT_S);
  if square then result := x * V_REF_FT_S else result := x;
end;

procedure readSection(a: Variant; sec, n: TXml);
begin
  var tag := sec.tag;
  if tag = 'fileheader' then
  begin
    var t := lambda (k: String): String => squash(text(child(n, k)));
    a.author := t('author');
    a.description := t('description');
    var notes := NewArr;
    for var c in childrenOf(n, 'note') do notes.push(squash(text(c)));
    a.notes := notes.join(#10#10);
    var l := child(n, 'license');
    if Assigned(l) then
    begin
      var g := function (k: String): String
        begin
          var v := l.attrs[k];
          if IsNullish(v) then v := text(child(l, k));
          result := squash(v);
        end;
      var name := g('licenseName');
      var url := g('licenseURL');
      if name = '' then name := squash(text(l));
      if (name <> '') or (url <> '') then a.license := Arr([name, url]);
    end;
  end
  else if tag = 'metrics' then
  begin
    a.wingAreaFt2 := impOr(child(n, 'wingarea'), 0);
    a.spanFt := impOr(child(n, 'wingspan'), 0);
    a.chordFt := impOr(child(n, 'chord'), 0);
    for var l in childrenOf(n, 'location') do
    begin
      var nm := JStr(OrElse(l.attrs.name, '')).ToUpper;
      if nm = 'VRP' then a.vrp := location(l)
      else if nm = 'EYEPOINT' then a.eye := location(l);
    end;
  end
  else if tag = 'mass_balance' then
  begin
    a.inertia := V3(impOr(child(n, 'ixx'), 0), impOr(child(n, 'iyy'), 0), impOr(child(n, 'izz'), 0));
    a.emptyLbs := impOr(child(n, 'emptywt'), 0);
    var l := child(n, 'location');
    if Assigned(l) then a.cg := location(l);
    a.weightLbs := JNum(a.weightLbs) + JNum(a.emptyLbs);
    for var pm in childrenOf(n, 'pointmass') do
    begin
      var w := impOr(child(pm, 'weight'), 0);
      a.weightLbs := JNum(a.weightLbs) + w;
      a.pointsLbs := JNum(a.pointsLbs) + w;
    end;
  end
  else if tag = 'propulsion' then
  begin
    for var tank in childrenOf(n, 'tank') do
    begin
      var fuel := IsUndef(tank.attrs.&type) or (JStr(tank.attrs.&type).ToUpper = 'FUEL');
      var have := impOr(child(tank, 'contents'), 0);
      a.weightLbs := JNum(a.weightLbs) + have;
      if fuel then
      begin
        a.fuelLbs := JNum(a.fuelLbs) + have;
        a.fuelCapLbs := JNum(a.fuelCapLbs) + impOr(child(tank, 'capacity'), have);
      end;
    end;
    for var e in childrenOf(n, 'engine') do
    begin
      var f := e.attrs.&file;
      if IsUndef(f) then continue;
      var th := child(e, 'thruster');
      var tf: Variant := JNull;
      if Assigned(th) then tf := Coalesce(th.attrs.&file, JNull);
      a.engines.push(Arr([f, tf]));
    end;
  end
  else if tag = 'ground_reactions' then
  begin
    for var c in childrenOf(n, 'contact') do
    begin
      var loc := child(c, 'location');
      if not Assigned(loc) then continue;
      var g := lambda (k: String): Float => numOr(text(child(c, k)), 0);
      var brake := text(child(c, 'brake_group')).ToUpper;
      a.contacts.push(O(['bogey', JStr(Coalesce(c.attrs.&type, 'BOGEY')).ToUpper = 'BOGEY', 'at', location(loc),
        'spring', perFt(child(c, 'spring_coeff')), 'damping', perFt(child(c, 'damping_coeff')), 'maxSteer', g('max_steer'),
        'brakes', (brake <> '') and (brake <> 'NONE'), 'retractable', g('retractable') > 0.5]));
    end;
  end
  else if (tag = 'flight_control') or (tag = 'system') or (tag = 'autopilot') then
  begin
    // control surface travel: an aerosurface_scale maps the command onto its range, times its gain
    for var c in descendants(n) do
    begin
      if c.tag <> 'aerosurface_scale' then continue;
      var outN := child(c, 'output'); var range := child(c, 'range');
      if not Assigned(outN) or not Assigned(range) then continue;
      var g := numOr(text(child(c, 'gain')), 1);
      var lo := num(text(child(range, 'min'))); var hi := num(text(child(range, 'max')));
      if not IsNullish(lo) and not IsNullish(hi) then
      begin
        var x := JNum(lo) * g; var y := JNum(hi) * g;
        a.travel.set(text(outN), Arr([Min(x, y), Max(x, y)]));
        if Truthy(Variant(text(outN)).includes('flap-pos-deg')) then a.flapsMaxDeg := Max(Abs(x), Abs(y));
      end;
    end;
    // the flaps: a kinematic component running through its settings (degrees)
    for var c in descendants(n) do
    begin
      if c.tag <> 'kinematic' then continue;
      var outN := child(c, 'output');
      if not Assigned(outN) or not Truthy(Variant(text(outN)).includes('flap-pos-deg')) then continue;
      var most: Float := 0;
      for var p in descendants(c) do
      begin
        if p.tag <> 'position' then continue;
        var v := num(text(p));
        if not IsNullish(v) then most := Max(most, Abs(JNum(v)));
      end;
      if most > 0 then a.flapsMaxDeg := most;
    end;
  end
  else if tag = 'aerodynamics' then
  begin
    for var c in n.children do
    begin
      if c.tag = 'function' then a.functions.push(Arr([Coalesce(c.attrs.name, ''), parseFunc(c)]))
      else if c.tag = 'axis' then
      begin
        var axis := Variant(JStr(OrElse(c.attrs.name, ''))).trim().toUpperCase();
        if not isOneOf(JStr(axis), ['LIFT', 'DRAG', 'SIDE', 'ROLL', 'PITCH', 'YAW']) then continue;
        var fs := NewArr;
        for var f in childrenOf(c, 'function') do
        begin
          var name := JStr(Coalesce(f.attrs.name, ''));
          var pf: Variant;
          try
            pf := parseFunc(f);
          except
            on e: Exception do JSThrow(name + ': ' + ErrText(e));
          end;
          fs.push(Arr([name, pf]));
        end;
        a.axes.push(Arr([axis, fs]));
      end;
    end;
  end;
end;

function parseJsbsim(xml: String; const dir: String; get: Variant): Variant;
begin
  result := Resolved(JNull).then(function (x: Variant): Variant
    begin
      var root := parseXml(xml);
      if not Assigned(root) or (root.tag <> 'fdm_config') then JSThrow('kein JSBSim-Flugzeug (kein <fdm_config>)');
      var a := emptyAircraft;
      a.name := Coalesce(root.attrs.name, '?');
      var secs := root.children;
      result := pSeq(secs.Length, function (i: Integer): Variant
        begin
          var sec := secs[i];
          // (a section may live in a file of its own)
          result := section(get, dir, sec).then(function (other: Variant): Variant
            begin
              var n := sec;
              if Truthy(other) then
              begin
                n := parseXml(JStr(other.text));
                if not Assigned(n) then JSThrow(JStr(other.path) + ': nicht lesbar');
              end;
              readSection(a, sec, n);
              result := Undefined;
            end);
        end).then(function (y: Variant): Variant
        begin
          if ArrLen(a.axes) = 0 then JSThrow('keine <aerodynamics>-Achsen');
          result := a;
        end);
    end);
end;

procedure setPolar(a, pol: Variant);
begin
  asm
    {
    const ac = @a, pl = @pol;
    const prop = (k) => ({ op: 'prop', k, neg: false });
    const val = (v) => ({ op: 'value', v });
    const curve = { op: 'table', t: { vars: [['aero/alpha-deg', false]], rows: pl.lift.map((x) => x[0]), cols: [], data: [pl.lift.map((x) => [x[1]])], breaks: [] } };
    const cl = { op: 'sum', args: [curve, { op: 'product', args: [prop('fcs/flap-pos-norm'), val(pl.flapCl)] }] };
    const cd = {
      op: 'sum',
      args: [
        val(pl.cd0),
        { op: 'product', args: [val(pl.k), prop('aero/polar/cl'), prop('aero/polar/cl')] },
        { op: 'product', args: [prop('fcs/flap-pos-norm'), val(pl.cdFlap)] },
        { op: 'product', args: [prop('gear/gear-pos-norm'), val(pl.cdGear)] },
      ],
    };
    const force = (c) => ({ op: 'product', args: [prop('aero/qbar-psf'), prop('metrics/Sw-sqft'), prop(c)] });
    ac.functions = [['aero/polar/cl', cl], ['aero/polar/cd', cd]];
    ac.axes = [['LIFT', [['aero/polar/lift', force('aero/polar/cl')]]], ['DRAG', [['aero/polar/drag', force('aero/polar/cd')]]]];
    }
  end;
end;

function forces(a: Variant; p: TProps): Variant;
begin
  p.setP('metrics/Sw-sqft', JNum(a.wingAreaFt2));
  p.setP('metrics/bw-ft', JNum(a.spanFt));
  p.setP('metrics/cbarw-ft', JNum(a.chordFt));
  for var i := 0 to ArrLen(a.functions) - 1 do p.setP(JStr(a.functions[i][0]), evalFunc(a.functions[i][1], p));
  var &out := O(['lift', 0, 'drag', 0, 'side', 0, 'roll', 0, 'pitch', 0, 'yaw', 0]);
  for var i := 0 to ArrLen(a.axes) - 1 do
  begin
    var axis := a.axes[i][0]; var fs := a.axes[i][1];
    var total: Float := 0;
    for var k := 0 to ArrLen(fs) - 1 do
    begin
      var v := evalFunc(fs[k][1], p);
      p.setP(JStr(fs[k][0]), v);
      total := total + v;
    end;
    var key := JStr(axis.toLowerCase());
    &out[key] := JNum(&out[key]) + total;
  end;
  result := &out;
end;

function state(a: Variant; kt, alphaDeg, betaDeg, rho: Float; const pqr: TVec; flapsDeg, flapsMax, elevator, aileron, rudder: Float): TProps;
begin
  var D2R := PI / 180;
  var p := TProps.Create;
  var v := kt * 1.68781;
  var al := alphaDeg * D2R; var b := betaDeg * D2R;
  var qbar := 0.5 * rho * v * v;
  var span := JNum(a.spanFt); var chord := JNum(a.chordFt);
  var fn: Float := 0;
  if flapsMax > 0 then fn := flapsDeg / flapsMax;
  p.setP('velocities/vt-fps', v);
  p.setP('velocities/u-aero-fps', v * Cos(al) * Cos(b));
  p.setP('velocities/v-aero-fps', v * Sin(b));
  p.setP('velocities/w-aero-fps', v * Sin(al) * Cos(b));
  p.setP('velocities/mach', v / 1116.4);
  p.setP('velocities/p-aero-rad_sec', pqr[0]);
  p.setP('velocities/q-aero-rad_sec', pqr[1]);
  p.setP('velocities/r-aero-rad_sec', pqr[2]);
  p.setP('velocities/p-rad_sec', pqr[0]);
  p.setP('velocities/q-rad_sec', pqr[1]);
  p.setP('velocities/r-rad_sec', pqr[2]);
  p.setP('atmosphere/rho-slugs_ft3', rho);
  p.setP('aero/qbar-psf', qbar);
  p.setP('aero/qbarUW-psf', qbar);
  p.setP('aero/alpha-rad', al);
  p.setP('aero/alpha-wing-rad', al);
  p.setP('aero/qbar-area', qbar * JNum(a.wingAreaFt2));
  p.setP('aero/qbarUV-psf', qbar);
  p.setP('aero/alpha-deg', alphaDeg);
  p.setP('aero/mag-alpha-rad', Abs(al));
  p.setP('aero/beta-rad', b);
  p.setP('aero/beta-deg', betaDeg);
  p.setP('aero/mag-beta-rad', Abs(b));
  p.setP('aero/mag-beta-deg', Abs(betaDeg));
  p.setP('aero/alphadot-rad_sec', 0);
  p.setP('aero/betadot-rad_sec', 0);
  p.setP('aero/bi2vel', span / (2 * Max(v, 1)));
  p.setP('aero/ci2vel', chord / (2 * Max(v, 1)));
  p.setP('aero/h_b-mac-ft', 10);
  p.setP('aero/h_b-cg-ft', 10);
  p.setP('aero/stall-hyst-norm', 0);
  p.setP('fcs/flap-pos-deg', flapsDeg);
  p.setP('fcs/flap-pos-norm', fn);
  p.setP('fcs/elevator-pos-rad', elevator);
  p.setP('fcs/elevator-pos-deg', elevator / D2R);
  p.setP('fcs/mag-elevator-pos-rad', Abs(elevator));
  p.setP('fcs/left-aileron-pos-rad', aileron);
  p.setP('fcs/right-aileron-pos-rad', -aileron);
  p.setP('fcs/aileron-pos-rad', aileron);
  p.setP('fcs/effective-aileron-pos', aileron);
  p.setP('fcs/rudder-pos-rad', rudder);
  p.setP('fcs/rudder-pos-deg', rudder / D2R);
  p.setP('fcs/speedbrake-pos-norm', 0);
  p.setP('fcs/spoiler-pos-norm', 0);
  p.setP('gear/gear-pos-norm', 1);
  p.setP('propulsion/engine/prop-induced-velocity_fps', 0);
  result := p;
end;

function coefficients(a: Variant; p: TProps): TFloatArray;
begin
  var f := forces(a, p);
  var qs := JNum(p.values.get('aero/qbar-psf')) * JNum(a.wingAreaFt2);
  if Abs(qs) < 1e-9 then qs := 1;
  var span := JNum(a.spanFt); var chord := JNum(a.chordFt);
  result := [JNum(f.lift) / qs, JNum(f.drag) / qs, JNum(f.side) / qs, JNum(f.roll) / RT(qs * span), JNum(f.pitch) / RT(qs * chord), JNum(f.yaw) / RT(qs * span)];
end;

function readPart(xml: String): Variant;
begin
  var r := parseXml(xml);
  if not Assigned(r) then JSThrow('leere Datei');
  var n := function (k: String): Variant
    begin
      var c := child(r, k);
      if Assigned(c) then result := num(c.text) else result := num(Undefined);
    end;
  var hp: Variant := Coalesce(n('maxhp'), Coalesce(n('maxpower'), 0));
  var p := O(['kind', r.tag, 'hp', hp, 'mil', 0, 'max', 0, 'augmented', false]);
  // (an electric engine's power is in watts)
  if r.tag = 'electric_engine' then
  begin
    if not IsNullish(n('power')) then p.hp := JNum(n('power')) / 745.7 else p.hp := 0;
  end;
  p.mil := Coalesce(n('milthrust'), 0);
  p.max := Max(JNum(Coalesce(n('maxthrust'), p.mil)), JNum(p.mil));
  p.augmented := JNum(Coalesce(n('augmented'), 0)) > 0.5;
  result := p;
end;

end.
