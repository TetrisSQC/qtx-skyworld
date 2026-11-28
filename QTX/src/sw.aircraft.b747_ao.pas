unit sw.aircraft.b747_ao;

// 1:1 port of NativeJS/src/aircraft/b747_ao.js and b747_ao_worker.js
// The 747 built without freezing the page. Its occlusion bake takes some 20 s,
// so the model is built here without it (well under a second) and the bake
// runs in a worker (role 'b747ao', see sw.workers). The result is kept in
// IndexedDB, keyed by a checksum of the geometry, so later starts get it at
// once and a changed model is baked again. Without workers or IndexedDB it
// still flies, just unshaded (or baked each time).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.b747_build, sw.workers;

type
  TWaitFn = procedure;
  TProgressFn = procedure(f: Float);

// Build the 747 with its occlusion, without blocking the page: a Promise of
// the TModel. onWait(): a bake has to run; onProgress(f): how far it is, 0..1.
function buildB747Async(onWait: TWaitFn; onProgress: TProgressFn): Variant;
// The worker's side (b747_ao_worker.js): bakes the whole model and sends back
// each piece's occlusion (the vertex colours' alpha).
procedure B747AoWorkerMain;

implementation

const
  DB = 'sw-ao';
  STORE = 'ao';

// A checksum of the model's geometry: changes whenever the model does.
function geometryKey(model: TModel): String;
begin
  var h: Integer := ToU32(2166136261);
  var n := 0;
  var f := F32(1);
  var u: Variant;
  asm @u = new Uint32Array((@f).buffer); end;
  for var p in model.pieces do
  begin
    var a := p.mesh.pos;
    n := n + a.Length;
    var i := 0;
    while i < a.Length do
    begin
      f[0] := a[i];
      h := ToU32(Imul(h xor Integer(u[0]), 16777619));
      i := i + 7;
    end;
  end;
  var hs: String;
  asm @hs = (@h).toString(16); end;
  result := 'b747:' + IntToStr(model.pieces.Length) + ':' + IntToStr(n) + ':' + hs;
end;

function openDb: Variant;
begin
  result := NewPromise(procedure (ok, no: Variant)
    begin
      asm
        const r = indexedDB.open(@DB, 1);
        r.onupgradeneeded = () => r.result.createObjectStore(@STORE);
        r.onsuccess = () => (@ok)(r.result);
        r.onerror = () => (@no)(r.error);
      end;
    end);
end;

function cacheGet(const key: String): Variant;
begin
  try
    result := openDb.then(function (db: Variant): Variant
      begin
        result := NewPromise(procedure (ok, no: Variant)
          begin
            asm
              const q = (@db).transaction(@STORE).objectStore(@STORE).get(@key);
              q.onsuccess = () => (@ok)(q.result ?? null);
              q.onerror = () => (@ok)(null);
            end;
          end);
      end).catch(function (e: Variant): Variant begin result := JNull; end);
  except
    result := Resolved(JNull);
  end;
end;

procedure cachePut(const key: String; ao: Variant);
begin
  try
    openDb.then(function (db: Variant): Variant
      begin
        try
          asm
            const tx = (@db).transaction(@STORE, 'readwrite');
            const st = tx.objectStore(@STORE);
            st.clear(); // only the current model's bake is worth keeping
            st.put(@ao, @key);
          end;
        except
        end;
        result := JNull;
      end).catch(function (e: Variant): Variant begin result := JNull; end);
  except
  end;
end;

function bakeInWorker(onProgress: TProgressFn): Variant;
begin
  result := NewPromise(procedure (ok, no: Variant)
    begin
      var w := SpawnWorker('b747ao');
      var onMsg: procedure (e: Variant) := procedure (e: Variant)
        begin
          if not IsUndef(e.data.progress) then
          begin
            if Assigned(onProgress) then onProgress(e.data.progress);
            exit;
          end;
          w.terminate();
          if Truthy(e.data.error) then
          begin
            var err: Variant;
            var msg := JStr(e.data.error);
            asm @err = new Error(@msg); end;
            CallFn(no, err);
          end else
            CallFn(ok, e.data.ao);
        end;
      var onErr: procedure (e: Variant) := procedure (e: Variant)
        begin
          w.terminate();
          var err: Variant;
          var msg := JStr(OrElse(e.message, 'worker failed'));
          asm @err = new Error(@msg); end;
          CallFn(no, err);
        end;
      asm (@w).onmessage = @onMsg; (@w).onerror = @onErr; end;
      w.postMessage(JNull);
    end);
end;

function fits(model: TModel; a: Variant): Boolean;
begin
  if not IsArrayJS(a) then exit(false);
  if ArrLen(a) <> model.pieces.Length then exit(false);
  for var i := 0 to model.pieces.Length - 1 do
    if ArrLen(a[i]) * 4 <> model.pieces[i].mesh.col.Length then exit(false);
  result := true;
end;

procedure applyAo(model: TModel; ao: Variant);
begin
  for var k := 0 to model.pieces.Length - 1 do
  begin
    var c := model.pieces[k].mesh.col;
    var a := ao[k];
    for var i := 0 to ArrLen(a) - 1 do c[i * 4 + 3] := a[i];
  end;
end;

function buildB747Async(onWait: TWaitFn; onProgress: TProgressFn): Variant;
begin
  var o: TB747Opts;
  o.noAo := true;
  var model := buildB747(o);
  var key := geometryKey(model);
  var mv: Variant;
  asm @mv = @model; end;
  result := cacheGet(key).then(function (ao: Variant): Variant
    begin
      if fits(model, ao) then
      begin
        applyAo(model, ao);
        exit(mv);
      end;
      if Assigned(onWait) then onWait();
      result := bakeInWorker(onProgress).then(function (baked: Variant): Variant
        begin
          if not fits(model, baked) then
          begin
            ConsoleWarn('747 occlusion bake does not match the model, flying unshaded');
            exit(mv);
          end;
          cachePut(key, baked);
          applyAo(model, baked);
          result := mv;
        end, function (e: Variant): Variant
        begin
          asm console.warn('747 occlusion bake failed, flying unshaded:', @e); end;
          result := mv;
        end);
    end);
end;

procedure B747AoWorkerMain;
begin
  OnMainMessage(procedure (e: Variant)
    begin
      try
        var o: TB747Opts;
        o.progress := procedure (f: Float)
          begin
            var msg := NewObj;
            msg.progress := f;
            PostToMain(msg);
          end;
        var model := buildB747(o);
        var ao := NewArr;
        var bufs := NewArr;
        for var p in model.pieces do
        begin
          var c := p.mesh.col;
          var a := F32(c.Length div 4);
          for var i := 0 to (c.Length div 4) - 1 do a[i] := c[i * 4 + 3];
          ao.push(a);
          bufs.push(a.buffer);
        end;
        var msg := NewObj;
        msg.ao := ao;
        PostToMain(msg, bufs);
      except
        on ex: Exception do
        begin
          var msg := NewObj;
          msg.error := ex.Message;
          PostToMain(msg);
        end;
      end;
    end);
end;

end.
