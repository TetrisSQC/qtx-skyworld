unit sw.fg.import;

// 1:1 port of NativeJS/src/fg/import.js
// Importing FlightGear aircraft from the player's own disk (hangar.rs, for
// the browser): a folder or a zip picked in the page is read directly, so no
// mirror and no CORS are involved. Only what the simulator needs is kept
// (hangar.rs `skipped`); the -set.xml with its includes (`flatten`,
// `read_set`) and the flight model's file tell what it is.
//
// Files are read through `get(path)` (a JS function giving text, null or a promise of
// them). The async functions are promise chains (pSeq runs steps one after another).
// Results are JS objects, as the original's.

interface

uses
  qtx.sysutils, sw.js, sw.fg.xml;

type
  TStepFn = function(i: Integer): Variant;

// {file, total, files}
function LIMITS: Variant;
// hangar.rs `skipped`: sounds, scripts, splash screens, documents and GUI are left out (XML in those folders is kept)
function skipped(const path: String): Boolean;
// a path with ./ and ../ folded; null if it climbs out
function normPath(p: Variant): Variant;
// hangar.rs `rel_path`: a path a file names, inside the aircraft, or null.
function relPath(const fileName: String; incl: Variant; const folder: String): Variant;
// hangar.rs `flatten`: a property file and what it includes, as a JS Map "sim/aero" -> "c172p" (a promise)
function flatten(get: Variant; const fileName, folder: String): Variant; overload;
function flatten(get: Variant; const fileName, folder, prefix: String; outM, ctx: Variant; depth: Integer): Variant; overload;
// hangar.rs `read_set` (a promise of {id, name, description, author, status, fdm, aero, model, eye, thumb})
function readSet(get: Variant; const id, folder: String): Variant;
// The flight model's own file: kind, size, empty mass, engines (a promise)
function readFdm(get, aset: Variant): Variant;
// hangar.rs `fit`: {base, why}
function baseType(aset, fdm: Variant): Variant;
// The aircraft in a list of paths: [{ root, folder, ids }]
function findAircraft(paths: Variant; fallbackName: String = 'aircraft'): Variant;
// the entries of a zip File/Blob (a promise of [{ name, size, csize, method, offset }])
function readZipDir(blob: Variant): Variant;
// one zip entry's bytes (a promise)
function readZipEntry(blob, e: Variant): Variant;
// get(p) as a promise
function callGet(get: Variant; p: Variant): Variant;
// run step(0) .. step(n - 1) one after another (each a value or a promise); a promise of undefined
function pSeq(n: Integer; step: TStepFn): Variant;

implementation

function LIMITS: Variant;
begin
  result := O(['file', 128 shl 20, 'total', 1 shl 30, 'files', 20000]);
end;

function callGet(get: Variant; p: Variant): Variant;
begin
  asm @result = Promise.resolve().then(() => (@get)(@p)); end;
end;

function pSeq(n: Integer; step: TStepFn): Variant;
var
  run: function(i: Integer): Variant;
begin
  run := function (i: Integer): Variant
    begin
      if i >= n then exit(Resolved(Undefined));
      result := Resolved(step(i)).then(lambda (x: Variant): Variant => run(i + 1));
    end;
  result := run(0);
end;

function skipped(const path: String): Boolean;
begin
  asm
    {
    const parts = (@path).split('/');
    const top = parts.length > 1 ? parts[0].toLowerCase() : '';
    const m = /\.([^./]+)$/.exec(@path);
    const ext = ((m && m[1]) || '').toLowerCase();
    if (['wav', 'ogg', 'mp3', 'flac', 'nas', 'pdf', 'odt', 'doc', 'docx', 'blend', 'blend1', 'xcf', 'psd', 'svg', 'html', 'htm'].includes(ext)) @result = true;
    else @result = ext !== 'xml' && ['sounds', 'splash', 'splashs', 'docs', 'doc', 'documentation', 'tutorials', 'help', 'gui', 'nasal'].includes(top);
    }
  end;
end;

function normPath(p: Variant): Variant;
begin
  var parts: Variant;
  asm @parts = String(@p).replace(/\\/g, '/').split('/'); end;
  var &out := NewArr;
  for var i := 0 to ArrLen(parts) - 1 do
  begin
    var s := JStr(parts[i]);
    if (s = '') or (s = '.') then continue;
    if s = '..' then
    begin
      if ArrLen(&out) = 0 then exit(JNull);
      &out.pop();
    end
    else &out.push(s);
  end;
  result := &out.join('/');
end;

function relPath(const fileName: String; incl: Variant; const folder: String): Variant;
begin
  if not Truthy(incl) then exit(JNull);
  var s: String;
  asm @s = String(@incl).trim().replace(/\\/g, '/'); end;
  var m: Variant;
  asm @m = /^\/?Aircraft\/([^/]+)\/(.*)$/i.exec(@s); end;
  if Truthy(m) then
  begin
    if JStr(m[1]).ToLower = folder.ToLower then exit(normPath(m[2]));
    exit(JNull);
  end;
  var dir := '';
  var f: Variant := fileName;
  if Truthy(f.includes('/')) then dir := JStr(f.slice(0, Integer(f.lastIndexOf('/')) + 1));
  result := normPath(dir + s);
end;

function flatten(get: Variant; const fileName, folder: String): Variant;
begin
  result := flatten(get, fileName, folder, '', NewMap, O(['seen', NewSet, 'budget', 256]), 0);
end;

function parseIntN(v: Variant): Variant;
begin
  asm @result = parseInt(@v, 10); end;
end;

function flatten(get: Variant; const fileName, folder, prefix: String; outM, ctx: Variant; depth: Integer): Variant;
var
  incl: Variant;

  procedure walk(e: TXml; const pre: String);
  begin
    var count := NewMap;
    for var c in e.children do
    begin
      var k := JNum(Coalesce(count.get(c.tag), 0));
      count.set(c.tag, k + 1);
      var pn := parseIntN(c.attrs.n);
      var idx: Float := k;
      if IsFiniteJS(pn) then idx := JNum(pn);
      var name := c.tag;
      if idx > 0 then name := c.tag + '[' + JStr(idx) + ']';
      var key := name;
      if pre <> '' then key := pre + '/' + name;
      if Truthy(c.attrs.include) then incl.push(Arr([c.attrs.include, key]));
      if c.children.Length > 0 then walk(c, key)
      else if not Truthy(outM.has(key)) then outM.set(key, c.text);
    end;
  end;

begin
  var sk := fileName + '|' + prefix;
  if (depth > 6) or (JNum(ctx.budget) <= 0) or Truthy(ctx.seen.has(sk)) then exit(Resolved(outM));
  ctx.seen.add(sk);
  ctx.budget := JNum(ctx.budget) - 1;
  result := callGet(get, fileName).then(function (text: Variant): Variant
    begin
      if IsNullish(text) then begin result := outM; exit; end;
      var root: TXml := nil;
      try
        root := parseXml(JStr(text));
      except
        begin result := outM; exit; end;
      end;
      if not Assigned(root) then begin result := outM; exit; end;
      incl := NewArr;
      walk(root, prefix);
      if Truthy(root.attrs.include) then incl.push(Arr([root.attrs.include, prefix]));
      var incs := incl;
      result := pSeq(ArrLen(incs), function (i: Integer): Variant
        begin
          var p := relPath(fileName, incs[i][0], folder);
          if Truthy(p) then result := flatten(get, JStr(p), folder, JStr(incs[i][1]), outM, ctx, depth + 1) else result := Undefined;
        end).then(lambda (x: Variant): Variant => outM);
    end);
end;

function readSet(get: Variant; const id, folder: String): Variant;
begin
  var fileName := id + '-set.xml';
  result := flatten(get, fileName, folder).then(function (m: Variant): Variant
    begin
      if JNum(m.size) = 0 then JSThrow(fileName + ' ist nicht lesbar');
      var v := function (k: String): String
        begin
          var x := m.get(k);
          if Truthy(x) then result := JStr(x) else result := '';
        end;
      var eye := NewArr;
      for var k in ['x-offset-m', 'y-offset-m', 'z-offset-m'] do eye.push(JParseFloat(m.get('sim/view/config/' + k)));
      var allFin := IsFiniteJS(eye[0]) and IsFiniteJS(eye[1]) and IsFiniteJS(eye[2]);
      var name := v('sim/description');
      if name = '' then name := id;
      var author: String;
      var a0 := v('sim/author');
      asm @author = (@a0).replace(/\s+/g, ' ').trim(); end;
      var model := relPath(fileName, v('sim/model/path'), folder);
      var thumb := relPath(fileName, v('sim/thumbnail'), folder);
      var eyeV: Variant := JNull;
      if allFin then eyeV := eye;
      result := O(['id', id, 'name', name, 'description', v('sim/long-description'), 'author', author, 'status', v('sim/status'),
        'fdm', v('sim/flight-model').ToLower, 'aero', v('sim/aero'), 'model', Coalesce(OrElse(model, ''), ''), 'eye', eyeV, 'thumb', OrElse(thumb, '')]);
    end);
end;

const
  LB = 0.453592;
  FT = 0.3048;

function numE(e: TXml; def: Float): Float;
begin
  if not Assigned(e) then exit(def);
  var x := JParseFloat(e.text);
  if IsFiniteJS(x) then result := JNum(x) else result := def;
end;

function unitOf(e: TXml): String;
begin
  if Assigned(e) and Truthy(e.attrs.&unit) then result := JStr(e.attrs.&unit) else result := '';
end;

function lenE(e: TXml): Float;
begin
  var x := numE(e, NaN);
  var u := unitOf(e);
  var m: Boolean;
  asm @m = /^(M|METERS?)$/i.test(@u); end;
  if m then result := x else result := x * FT;
end;

function areaE(e: TXml): Float;
begin
  var x := numE(e, NaN);
  var u := unitOf(e);
  var m: Boolean;
  asm @m = /^M2$/i.test(@u); end;
  if m then result := x else result := x * FT * FT;
end;

function massE(e: TXml): Float;
begin
  var x := numE(e, NaN);
  var u := unitOf(e);
  var m: Boolean;
  asm @m = /^KG$/i.test(@u); end;
  if m then result := x else result := x * LB;
end;

// the first of paths get can read: a promise of [path, text] (or [null, null])
function tryGetAll(get, paths: Variant): Variant;
var
  run: function(i: Integer): Variant;
begin
  run := function (i: Integer): Variant
    begin
      if i >= ArrLen(paths) then exit(Resolved(Arr([JNull, JNull])));
      var p := paths[i];
      result := callGet(get, p).then(function (t: Variant): Variant
        begin
          if Truthy(t) then result := Arr([p, t]) else result := run(i + 1);
        end);
    end;
  result := run(0);
end;

function engineType(const tag, thr: String): String;
begin
  asm
    {
    const tg = @tag;
    @result = /piston/.test(tg) ? 'piston' : /turboprop/.test(tg) ? 'turboprop' : /turbine/.test(tg) ? 'turbine' : /rocket/.test(tg) ? 'rocket' : /electric/.test(tg) ? 'electric' : /prop/i.test(@thr) ? 'piston' : 'unbekannt';
    }
  end;
end;

function hasProp(const s: String): Boolean;
begin
  asm @result = /prop/i.test(@s); end;
end;

function readFdm(get, aset: Variant): Variant;
begin
  var &out := O(['kind', aset.fdm, 'name', '', 'spanM', NaN, 'areaM2', NaN, 'emptyKg', NaN, 'engines', NewArr, 'rotor', false, 'license', '']);
  if not Truthy(aset.aero) then exit(Resolved(&out));
  var aero := JStr(aset.aero);
  if JStr(aset.fdm) = 'jsb' then
  begin
    result := tryGetAll(get, Arr([aero + '.xml', 'FDM/' + aero + '.xml', 'JSBSim/' + aero + '.xml', 'Systems/' + aero + '.xml'])).then(function (ft: Variant): Variant
      begin
        var fileName := ft[0]; var text := ft[1];
        if not Truthy(text) then exit(&out);
        var r := parseXml(JStr(text));
        if Assigned(r) and Truthy(r.attrs.name) then &out.name := r.attrs.name;
        var fh := child(r, 'fileheader');
        var ln := child(child(fh, 'license'), 'licenseName');
        var lic: Variant := '';
        if Assigned(ln) then lic := ln.text;
        if not Truthy(lic) and Assigned(child(fh, 'license')) then lic := child(fh, 'license').attrs.name;
        if not Truthy(lic) then lic := '';
        &out.license := lic;
        &out.spanM := lenE(at(r, 'metrics/wingspan'));
        &out.areaM2 := areaE(at(r, 'metrics/wingarea'));
        &out.emptyKg := massE(at(r, 'mass_balance/emptywt'));
        var fs: Variant := fileName;
        var dir := '';
        if Truthy(fs.includes('/')) then dir := JStr(fs.slice(0, Integer(fs.lastIndexOf('/')) + 1));
        var engs := childrenOf(child(r, 'propulsion'), 'engine');
        result := pSeq(engs.Length, function (i: Integer): Variant
          begin
            var e := engs[i];
            var ef := JStr(Coalesce(OrElse(e.attrs.&file, ''), ''));
            var thr := '';
            var th := child(e, 'thruster');
            if Assigned(th) and Truthy(th.attrs.&file) then thr := JStr(th.attrs.&file);
            result := tryGetAll(get, Arr(['Engines/' + ef + '.xml', dir + 'Engines/' + ef + '.xml', 'engines/' + ef + '.xml'])).then(function (r2: Variant): Variant
              begin
                var et := r2[1];
                var er: TXml := nil;
                if Truthy(et) then er := parseXml(JStr(et));
                var tag := '';
                if Assigned(er) then tag := er.tag;
                &out.engines.push(O(['type', engineType(tag, thr), 'afterburner', numE(child(er, 'augmented'), 0) > 0, 'prop', hasProp(thr)]));
                result := Undefined;
              end);
          end).then(lambda (x: Variant): Variant => &out);
      end);
  end
  else if JStr(aset.fdm) = 'yasim' then
  begin
    result := tryGetAll(get, Arr([aero + '.xml', 'FDM/' + aero + '.xml', 'YASim/' + aero + '.xml'])).then(function (ft: Variant): Variant
      begin
        var text := ft[1];
        if not Truthy(text) then exit(&out);
        var r := parseXml(JStr(text));
        var ms: Variant := Undefined;
        if Assigned(r) then ms := r.attrs.mass;
        &out.emptyKg := JNum(JParseFloat(ms)) * LB;
        var w := child(r, 'wing');
        if Assigned(w) then &out.spanM := 2 * JNum(JParseFloat(OrElse(w.attrs.length, 'NaN')));
        &out.rotor := Assigned(child(r, 'rotor'));
        for var p in childrenOf(r, 'propeller') do
        begin
          var ty := 'piston';
          if Assigned(child(p, 'turbine-engine')) then ty := 'turboprop';
          &out.engines.push(O(['type', ty, 'afterburner', false, 'prop', true]));
        end;
        for var j in childrenOf(r, 'jet') do
          &out.engines.push(O(['type', 'turbine', 'afterburner', JNum(JParseFloat(OrElse(j.attrs.afterburner, '0'))) > 0, 'prop', false]));
        for var t in childrenOf(r, 'thruster') do
          &out.engines.push(O(['type', 'rocket', 'afterburner', false, 'prop', false]));
        result := &out;
      end);
  end
  else result := Resolved(&out);
end;

function baseType(aset, fdm: Variant): Variant;
begin
  asm
    {
    const st = @aset, fd = @fdm;
    if (st.fdm !== 'jsb' && st.fdm !== 'yasim') @result = { base: null, why: 'Flugmodell „' + (st.fdm || '?') + '“ wird nicht unterstützt (nur JSBSim und YASim)' };
    else if (fd.rotor || /heli|rotor/i.test(st.aero)) @result = { base: null, why: 'Hubschrauber werden nicht unterstützt' };
    else if (!fd.engines.length) @result = { base: null, why: 'Keine Triebwerke gefunden (Segelflugzeug?)' };
    else if (fd.engines.some((e) => e.type === 'rocket')) @result = { base: null, why: 'Raketenantrieb wird nicht unterstützt' };
    else if (fd.engines.some((e) => e.type === 'electric')) @result = { base: null, why: 'Elektroantrieb wird nicht unterstützt' };
    else if (fd.engines.some((e) => e.prop || e.type === 'piston' || e.type === 'turboprop')) @result = { base: 'c172', why: 'Propeller: fliegt auf Basis der Cessna 172' };
    else if (fd.engines.some((e) => e.afterburner) || (fd.emptyKg > 0 && fd.emptyKg < 25000)) @result = { base: 'fa18', why: 'Jet unter 25 t oder mit Nachbrenner: Basis F/A-18' };
    else @result = { base: 'b747', why: 'Großer Jet: Basis Boeing 747' };
    }
  end;
end;

function findAircraft(paths: Variant; fallbackName: String = 'aircraft'): Variant;
begin
  var by := NewMap;
  for var i := 0 to ArrLen(paths) - 1 do
  begin
    var p := paths[i];
    var m: Variant;
    asm @m = /^(.*\/)?([^/]+)-set\.xml$/i.exec(@p); end;
    if not Truthy(m) then continue;
    var root := JStr(OrElse(m[1], ''));
    // (a -set.xml deeper than the aircraft's top folder is not one: Models/...)
    var depthN: Integer;
    asm @depthN = (@root).split('/').filter(Boolean).length; end;
    if depthN > 2 then continue;
    if not Truthy(by.has(root)) then by.set(root, NewArr);
    by.get(root).push(m[2]);
  end;
  // keep the shallowest roots: a variant folder inside another aircraft's folder belongs to it
  var roots: Variant;
  asm @roots = [...(@by).keys()].sort((a, b) => a.length - b.length); end;
  var &out := NewArr;
  for var i := 0 to ArrLen(roots) - 1 do
  begin
    var r := JStr(roots[i]);
    var inside := false;
    for var k := 0 to ArrLen(&out) - 1 do
    begin
      var o2 := JStr(&out[k].root);
      if (o2 <> '') and Truthy(Variant(r).startsWith(o2)) then inside := true;
    end;
    if inside then continue;
    var folder: String;
    var ids := by.get(r);
    asm
      {
      const parts = (@r).split('/').filter(Boolean);
      @folder = (parts[parts.length - 1] || @fallbackName).replace(/[^\w.-]+/g, '_');
      (@ids).sort((a, b) => a.length - b.length || a.localeCompare(b));
      }
    end;
    &out.push(O(['root', r, 'folder', folder, 'ids', ids]));
  end;
  result := &out;
end;

// ---------------------------------------------------------------- zip (no library)

function sliceBytes(blob: Variant; a, b: Float): Variant;
begin
  result := blob.slice(a, b).arrayBuffer().then(lambda (ab: Variant): Variant => U8(ab));
end;

function readZipDir(blob: Variant): Variant;
begin
  var tailLen := Min(JNum(blob.size), 65558);
  result := sliceBytes(blob, JNum(blob.size) - tailLen, JNum(blob.size)).then(function (tail: Variant): Variant
    begin
      var dv: Variant;
      asm @dv = new DataView((@tail).buffer); end;
      var e := -1;
      var i := ArrLen(tail) - 22;
      while i >= 0 do
      begin
        if JNum(dv.getUint32(i, true)) = $06054b50 then
        begin
          e := i;
          break;
        end;
        i := i - 1;
      end;
      if e < 0 then JSThrow('Keine Zip-Datei (Verzeichnis nicht gefunden)');
      var count := Round(JNum(dv.getUint16(e + 10, true)));
      var size := JNum(dv.getUint32(e + 12, true)); var off := JNum(dv.getUint32(e + 16, true));
      if (off = 4294967295) or (count = $ffff) then JSThrow('Zip64 wird nicht unterstützt');
      result := sliceBytes(blob, off, off + size).then(function (cd: Variant): Variant
        begin
          var cv, tdec: Variant;
          asm @cv = new DataView((@cd).buffer); @tdec = new TextDecoder(); end;
          var &out := NewArr;
          var p := 0; var k := 0;
          while (k < count) and (p + 46 <= ArrLen(cd)) do
          begin
            if JNum(cv.getUint32(p, true)) <> $02014b50 then JSThrow('Zip-Verzeichnis beschädigt');
            var method := cv.getUint16(p + 10, true);
            var csize := cv.getUint32(p + 20, true); var usize := cv.getUint32(p + 24, true);
            var nl := Round(JNum(cv.getUint16(p + 28, true))); var xl := Round(JNum(cv.getUint16(p + 30, true))); var cl := Round(JNum(cv.getUint16(p + 32, true)));
            var lho := cv.getUint32(p + 42, true);
            var name := JStr(tdec.decode(cd.subarray(p + 46, p + 46 + nl)));
            if not Truthy(Variant(name).endsWith('/')) then &out.push(O(['name', name, 'size', usize, 'csize', csize, 'method', method, 'offset', lho]));
            p := p + 46 + nl + xl + cl;
            k := k + 1;
          end;
          result := &out;
        end);
    end);
end;

function readZipEntry(blob, e: Variant): Variant;
begin
  var off := JNum(e.offset);
  result := blob.slice(off, off + 30).arrayBuffer().then(function (ab: Variant): Variant
    begin
      var h: Variant;
      asm @h = new DataView(@ab); end;
      if JNum(h.getUint32(0, true)) <> $04034b50 then JSThrow('Zip-Eintrag ' + JStr(e.name) + ' beschädigt');
      var start := off + 30 + JNum(h.getUint16(26, true)) + JNum(h.getUint16(28, true));
      var data := blob.slice(start, start + JNum(e.csize));
      var method := Round(JNum(e.method));
      if method = 0 then exit(data.arrayBuffer().then(lambda (x: Variant): Variant => U8(x)));
      if method <> 8 then JSThrow('Kompression ' + IntToStr(method) + ' in ' + JStr(e.name) + ' wird nicht unterstützt');
      asm @result = new Response((@data).stream().pipeThrough(new DecompressionStream('deflate-raw'))).arrayBuffer().then((x) => new Uint8Array(x)); end;
    end);
end;

end.
