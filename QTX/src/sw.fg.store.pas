unit sw.fg.store;

// 1:1 port of NativeJS/src/fg/store.js
// Where imported FlightGear aircraft live in the browser: IndexedDB (works in
// every browser, Safari included, and holds Blobs). One store of files keyed
// "<folder>/<path>", one of descriptions keyed by folder. Then the import
// itself: a folder or a zip from the player's disk, filtered, inspected and
// stored (sw.fg.import does the reading).
//
// The IndexedDB requests and transactions are wrapped in promises (db, req, tx);
// everything else is the original's flow as promise chains.

interface

uses
  qtx.sysutils, sw.js, sw.fg.import, sw.fg.fit;

// every imported aircraft's description, newest first (a promise of an array)
function listAircraft: Variant;
// one stored file as a Blob, or null (a promise)
function getFile(const folder, path: String): Variant;
function removeAircraft(const folder: String): Variant;
// Readers for a stored aircraft's files (a promise of { get, getBytes }): a path is found whatever its case.
function storedFiles(const folder: String): Variant;
// The flight model of a stored aircraft, fitted again (a promise of the fit's result)
function fitStored(const folder: String): Variant;
// the files of a folder dropped on the page (a promise of [{ path, file }])
function filesFromDrop(dt: Variant): Variant;
// Import what the player picked: files = [{ path, file }]; onProgress(text, 0..1). A promise of the descriptions stored.
function importFiles(files: Variant; onProgress: Variant): Variant;
// fg/fit.js BASES: the base aircraft an import can fly as (truthy per id)
function FG_BASES: Variant;

implementation

var
  dbp: Variant;

function openDb: Variant;
begin
  if not Truthy(dbp) then
    asm
      {
        @dbp = new Promise((ok, bad) => {
          const r = indexedDB.open('skyworld-fg', 1);
          r.onupgradeneeded = () => {
            r.result.createObjectStore('files');
            r.result.createObjectStore('aircraft', { keyPath: 'folder' });
          };
          r.onsuccess = () => ok(r.result);
          r.onerror = () => bad(r.error);
        });
      }
    end;
  result := dbp;
end;

// a request as a promise
function req(r: Variant): Variant;
begin
  asm @result = new Promise((ok, bad) => (((@r).onsuccess = () => ok((@r).result)), ((@r).onerror = () => bad((@r).error)))); end;
end;

type
  TTxFn = function(t: Variant): Variant;

// fn(transaction) inside a transaction; its result once the transaction completed
function tx(stores: Variant; const mode: String; fn: TTxFn): Variant;
begin
  result := openDb.then(function (d: Variant): Variant
    begin
      var t := d.transaction(stores, mode);
      result := Resolved(fn(t)).then(function (out: Variant): Variant
        begin
          var done: Variant;
          asm
            {
              const t = @t;
              @done = new Promise((ok, bad) => ((t.oncomplete = ok), (t.onerror = () => bad(t.error)), (t.onabort = () => bad(t.error || new Error('abgebrochen')))));
            }
          end;
          result := done.then(lambda (x: Variant): Variant => out);
        end);
    end);
end;

function listAircraft: Variant;
begin
  result := tx(Arr(['aircraft']), 'readonly', lambda (t: Variant): Variant => req(t.objectStore('aircraft').getAll())).then(function (all: Variant): Variant
    begin
      asm @result = (@all).sort((a, b) => b.imported - a.imported); end;
    end).catch(function (e: Variant): Variant
    begin
      asm console.warn('hangar:', (@e) && (@e).message); end;
      result := NewArr;
    end);
end;

function getFile(const folder, path: String): Variant;
begin
  var key := folder + '/' + path;
  result := tx(Arr(['files']), 'readonly', lambda (t: Variant): Variant => req(t.objectStore('files').get(key))).then(lambda (b: Variant): Variant => OrElse(b, JNull));
end;

function keyRange(const folder: String): Variant;
begin
  asm @result = IDBKeyRange.bound((@folder) + '/', (@folder) + '/￿'); end;
end;

function removeAircraft(const folder: String): Variant;
begin
  result := tx(Arr(['files', 'aircraft']), 'readwrite', function (t: Variant): Variant
    begin
      t.objectStore('files').delete(keyRange(folder));
      t.objectStore('aircraft').delete(folder);
      result := Undefined;
    end);
end;

// a blob's text, or null
function blobText(b: Variant): Variant;
begin
  if not Truthy(b) then exit(Resolved(JNull));
  result := b.text();
end;

// a reader for a stored aircraft's text files (sw.fg.import / sw.fg.fit take one)
function storedGet(const folder: String): Variant;
begin
  var cache := NewMap;
  var f := function (p: Variant): Variant
    begin
      if Truthy(cache.has(p)) then exit(Resolved(cache.get(p)));
      result := getFile(folder, JStr(p)).catch(lambda (e: Variant): Variant => JNull).then(lambda (b: Variant): Variant => blobText(b)).then(function (t: Variant): Variant
        begin
          cache.set(p, t);
          result := t;
        end);
    end;
  asm @result = @f; end;
end;

function storedFiles(const folder: String): Variant;
begin
  result := tx(Arr(['files']), 'readonly', lambda (t: Variant): Variant => req(t.objectStore('files').getAllKeys(keyRange(folder)))).then(function (keys: Variant): Variant
    begin
      var lower := NewMap;
      var n := Length(folder) + 1;
      for var i := 0 to ArrLen(keys) - 1 do
      begin
        var rel := keys[i].slice(n);
        lower.set(rel.toLowerCase(), rel);
      end;
      var blob := function (p: Variant): Variant
        begin
          if IsNullish(p) then exit(Resolved(JNull));
          var real := lower.get(JStr(p).ToLower);
          if IsUndef(real) then exit(Resolved(JNull));
          result := getFile(folder, JStr(real)).catch(lambda (e: Variant): Variant => JNull);
        end;
      var texts := NewMap;
      var getT := function (p: Variant): Variant
        begin
          if Truthy(texts.has(p)) then exit(Resolved(texts.get(p)));
          result := blob(p).then(lambda (b: Variant): Variant => blobText(b)).then(function (t: Variant): Variant
            begin
              texts.set(p, t);
              result := t;
            end);
        end;
      var getB := function (p: Variant): Variant
        begin
          result := blob(p).then(function (b: Variant): Variant
            begin
              if not Truthy(b) then exit(JNull);
              result := b.arrayBuffer().then(lambda (ab: Variant): Variant => U8(ab));
            end);
        end;
      var gv, bv: Variant;
      asm @gv = @getT; @bv = @getB; end;
      result := O(['get', gv, 'getBytes', bv]);
    end);
end;

function baseName(const b: String): String;
begin
  if b = 'c172' then result := 'Cessna 172'
  else if b = 'b747' then result := 'Boeing 747'
  else if b = 'fa18' then result := 'F/A-18C Hornet'
  else result := b;
end;

function fitStored(const folder: String): Variant;
begin
  result := tx(Arr(['aircraft']), 'readonly', lambda (t: Variant): Variant => req(t.objectStore('aircraft').get(folder))).then(function (meta: Variant): Variant
    begin
      if not Truthy(meta) then exit(O(['ok', false, 'why', folder + ' ist nicht (mehr) importiert']));
      var get := storedGet(folder);
      result := readSet(get, JStr(meta.variants[0].id), folder).then(function (st: Variant): Variant
        begin
          result := fitAircraft(get, st, O(['folder', folder, 'name', meta.name]));
        end).then(function (r: Variant): Variant
        begin
          meta.fit := O(['ok', r.ok, 'base', OrElse(r.base, JNull), 'why', OrElse(r.why, ''), 'notes', OrElse(r.notes, NewArr), 'summary', OrElse(r.summary, JNull)]);
          if Truthy(r.ok) then meta.why := 'Fliegt auf Basis der ' + baseName(JStr(r.base)) else meta.why := r.why;
          result := tx(Arr(['aircraft']), 'readwrite', function (t: Variant): Variant
            begin
              t.objectStore('aircraft').put(meta);
              result := Undefined;
            end).then(lambda (x: Variant): Variant => r);
        end);
    end);
end;

// ---------------------------------------------------------------- import

function filesFromDrop(dt: Variant): Variant;
begin
  asm
    {
      const dt = @dt;
      @result = (async () => {
        const items = [...(dt.items || [])].map((i) => i.webkitGetAsEntry?.()).filter(Boolean);
        if (!items.length) return [...(dt.files || [])].map((f) => ({ path: f.name, file: f }));
        const out = [];
        const walk = async (e, pre) => {
          if (e.isFile) {
            const f = await new Promise((ok, bad) => e.file(ok, bad));
            out.push({ path: pre + e.name, file: f });
          } else if (e.isDirectory) {
            const r = e.createReader();
            for (;;) {
              const batch = await new Promise((ok, bad) => r.readEntries(ok, bad));
              if (!batch.length) break;
              for (const c of batch) await walk(c, pre + e.name + '/');
            }
          }
        };
        for (const e of items) await walk(e, '');
        return out;
      })();
    }
  end;
end;

procedure report(onProgress: Variant; const text: String; f: Float);
begin
  if Truthy(onProgress) then
  begin
    var cb := onProgress;
    asm (@cb)(@text, @f); end;
  end;
end;

function isZip(const p: String): Boolean;
begin
  asm @result = /\.zip$/i.test(@p); end;
end;

function entriesOf(files: Variant; var source: String): Variant;
begin
  // a zip is read through its directory; a folder is there already
  if (ArrLen(files) = 1) and isZip(JStr(files[0].path)) then
  begin
    var z := files[0].file;
    source := JStr(files[0].path);
    result := readZipDir(z).then(function (ents: Variant): Variant
      begin
        result := NewArr;
        for var i := 0 to ArrLen(ents) - 1 do
        begin
          var e := ents[i];
          var bf := function: Variant
            begin
              result := readZipEntry(z, e).then(function (bytes: Variant): Variant
                begin
                  asm @result = new Blob([@bytes]); end;
                end);
            end;
          var bv: Variant;
          asm @bv = @bf; end;
          result.push(O(['path', e.name, 'size', e.size, 'blob', bv]));
        end;
      end);
  end
  else
  begin
    if ArrLen(files) > 0 then source := JStr(files[0].path.split('/')[0]) else source := '';
    if source = '' then source := 'Ordner';
    result := NewArr;
    for var i := 0 to ArrLen(files) - 1 do
    begin
      var f := files[i];
      var bf := function: Variant begin result := Resolved(f.file); end;
      var bv: Variant;
      asm @bv = @bf; end;
      result.push(O(['path', f.path, 'size', f.file.size, 'blob', bv]));
    end;
    result := Resolved(result);
  end;
end;

function callBlob(e: Variant): Variant;
begin
  asm @result = Promise.resolve().then(() => (@e).blob()); end;
end;

function importOne(a, entries: Variant; const source: String; onProgress: Variant): Variant;
begin
  var root := JStr(a.root);
  var folder := JStr(a.folder);
  var mine := NewArr;
  for var i := 0 to ArrLen(entries) - 1 do
  begin
    var e := entries[i];
    if Truthy(e.path.startsWith(root)) then
    begin
      var c: Variant;
      var rel := e.path.slice(Length(root));
      asm @c = { ...(@e), rel: @rel }; end;
      mine.push(c);
    end;
  end;
  var byRel := NewMap;
  for var i := 0 to ArrLen(mine) - 1 do byRel.set(mine[i].rel, mine[i]);
  var texts := NewMap;
  var getF := function (p: Variant): Variant
    begin
      if Truthy(texts.has(p)) then exit(Resolved(texts.get(p)));
      var e := byRel.get(p);
      if not Truthy(e) then
        asm { const lp = String(@p).toLowerCase(); @e = [...(@byRel).values()].find((x) => x.rel.toLowerCase() === lp); } end;
      var tp: Variant;
      if Truthy(e) and (JNum(e.size) < (8 shl 20)) then tp := callBlob(e).then(lambda (b: Variant): Variant => b.text()) else tp := Resolved(JNull);
      result := tp.then(function (t: Variant): Variant
        begin
          texts.set(p, t);
          result := t;
        end);
    end;
  var get: Variant;
  asm @get = @getF; end;
  report(onProgress, folder + ': lese Beschreibung …', 0);
  var sets := NewArr;
  result := pSeq(ArrLen(a.ids), function (i: Integer): Variant
    begin
      result := readSet(get, JStr(a.ids[i]), folder).then(function (st: Variant): Variant
        begin
          sets.push(st);
          result := Undefined;
        end).catch(lambda (e: Variant): Variant => Undefined);
    end).then(function (x: Variant): Variant
    begin
      if ArrLen(sets) = 0 then JSThrow(folder + ': keine lesbare *-set.xml');
      var st := sets[0];
      result := readFdm(get, st).then(function (fdm: Variant): Variant
        begin
          var fitB := baseType(st, fdm);
          // our flight model fitted to it (sw.fg.fit); the spec itself is made again when it flies
          result := fitAircraft(get, st, O(['folder', folder])).then(function (fitted: Variant): Variant
            begin
              result := callGet(get, JStr(st.id) + '-set.xml').then(function (headT: Variant): Variant
                begin
                  // the license: the flight model's header, the set file's comments, else FGAddon's GPL
                  var head := JStr(OrElse(headT, '')).Copy(1, 12000);
                  var license: Variant := fdm.license;
                  if not Truthy(license) then
                  begin
                    var gpl: Boolean;
                    asm @gpl = /GNU General Public License/.test(@head); end;
                    if gpl then license := 'GNU GPL' else license := 'GPL (FGAddon, sofern nicht anders angegeben)';
                  end;
                  // what is kept
                  var keep := NewArr;
                  for var i := 0 to ArrLen(mine) - 1 do if not skipped(JStr(mine[i].rel)) then keep.push(mine[i]);
                  var lim := LIMITS;
                  if ArrLen(keep) > JNum(lim.files) then JSThrow(folder + ': zu viele Dateien (' + IntToStr(ArrLen(keep)) + ', höchstens ' + JStr(lim.files) + ')');
                  var total: Float := 0;
                  for var i := 0 to ArrLen(keep) - 1 do total := total + JNum(keep[i].size);
                  if total > JNum(lim.total) then JSThrow(folder + ': zu groß (' + JStr(MathRound(total / 1e6)) + ' MB, höchstens ' + JStr(JNum(lim.total) / 1e9) + ' GB)');
                  for var i := 0 to ArrLen(keep) - 1 do
                    if JNum(keep[i].size) > JNum(lim.file) then JSThrow(folder + ': ' + JStr(keep[i].rel) + ' ist größer als ' + IntToStr(Round(JNum(lim.file)) shr 20) + ' MB');
                  result := removeAircraft(folder).then(function (y: Variant): Variant
                    begin
                      // in batches, so a big aircraft does not hold everything in memory at once
                      var i := 0;
                      var nextBatch: function: Variant;
                      nextBatch := function: Variant
                        begin
                          if i >= ArrLen(keep) then exit(Resolved(Undefined));
                          var batch := NewArr;
                          var bytes: Float := 0;
                          var fill: function: Variant;
                          fill := function: Variant
                            begin
                              if not ((i < ArrLen(keep)) and (ArrLen(batch) < 200) and (bytes < (64 shl 20))) then exit(Resolved(Undefined));
                              var e := keep[i];
                              i := i + 1;
                              result := callBlob(e).then(function (b: Variant): Variant
                                begin
                                  batch.push(Arr([e.rel, b]));
                                  bytes := bytes + JNum(e.size);
                                  result := fill();
                                end);
                            end;
                          result := fill().then(function (z: Variant): Variant
                            begin
                              result := tx(Arr(['files']), 'readwrite', function (t: Variant): Variant
                                begin
                                  var sto := t.objectStore('files');
                                  for var k := 0 to ArrLen(batch) - 1 do sto.put(batch[k][1], folder + '/' + JStr(batch[k][0]));
                                  result := Undefined;
                                end);
                            end).then(function (z: Variant): Variant
                            begin
                              report(onProgress, folder + ': ' + IntToStr(i) + ' von ' + IntToStr(ArrLen(keep)) + ' Dateien', i / ArrLen(keep));
                              result := nextBatch();
                            end);
                        end;
                      result := nextBatch();
                    end).then(function (y: Variant): Variant
                    begin
                      var thumb := '';
                      var cands := Arr([st.thumb, 'thumbnail.jpg', 'thumbnail.png']);
                      for var k := 0 to 2 do
                      begin
                        var p := cands[k];
                        if Truthy(p) and Truthy(byRel.has(p)) and not skipped(JStr(p)) then
                        begin
                          thumb := JStr(p);
                          break;
                        end;
                      end;
                      var variants := NewArr;
                      for var k := 0 to ArrLen(sets) - 1 do variants.push(O(['id', sets[k].id, 'name', sets[k].name]));
                      var why: Variant;
                      if Truthy(fitted.ok) then
                      begin
                        var bn := JStr(fitted.base);
                        if bn = 'c172' then bn := 'Cessna 172';
                        why := 'Fliegt auf Basis der ' + bn;
                      end
                      else why := OrElse(fitted.why, fitB.why);
                      var meta := O([
                        'folder', folder, 'name', st.name, 'description', st.description, 'author', st.author, 'status', st.status, 'variants', variants,
                        'fdm', O(['kind', st.fdm, 'aero', st.aero, 'spanM', fdm.spanM, 'areaM2', fdm.areaM2, 'emptyKg', fdm.emptyKg, 'engines', fdm.engines]),
                        'model', st.model, 'eye', st.eye, 'base', OrElse(fitted.base, fitB.base), 'why', why,
                        'fit', O(['ok', fitted.ok, 'base', OrElse(fitted.base, JNull), 'why', OrElse(fitted.why, ''), 'notes', OrElse(fitted.notes, NewArr), 'summary', OrElse(fitted.summary, JNull)]),
                        'license', license, 'files', ArrLen(keep), 'skipped', ArrLen(mine) - ArrLen(keep), 'bytes', total, 'thumb', thumb, 'source', source, 'imported', DateNow]);
                      result := tx(Arr(['aircraft']), 'readwrite', function (t: Variant): Variant
                        begin
                          t.objectStore('aircraft').put(meta);
                          result := Undefined;
                        end).then(lambda (z: Variant): Variant => meta);
                    end);
                end);
            end);
        end);
    end);
end;

function importFiles(files: Variant; onProgress: Variant): Variant;
begin
  var source := '';
  if (ArrLen(files) = 1) and isZip(JStr(files[0].path)) then report(onProgress, 'Lese Zip-Verzeichnis …', 0);
  result := Resolved(JNull).then(lambda (x: Variant): Variant => entriesOf(files, source)).then(function (entries: Variant): Variant
    begin
      var fallback: String;
      asm @fallback = (@source).replace(/\.zip$/i, '').split('/').pop(); end;
      var paths := NewArr;
      for var i := 0 to ArrLen(entries) - 1 do paths.push(entries[i].path);
      var found := findAircraft(paths, fallback);
      if ArrLen(found) = 0 then JSThrow('Kein FlightGear-Flugzeug gefunden: Es fehlt eine *-set.xml (im Hauptordner des Flugzeugs).');
      var done := NewArr;
      result := pSeq(ArrLen(found), function (k: Integer): Variant
        begin
          result := importOne(found[k], entries, source, onProgress).then(function (meta: Variant): Variant
            begin
              done.push(meta);
              result := Undefined;
            end);
        end).then(lambda (z: Variant): Variant => done);
    end);
end;

function FG_BASES: Variant;
begin
  result := BASES;
end;

end.
