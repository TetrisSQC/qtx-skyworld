unit sw.workers;

// Web workers for the QTX build. The JS original starts module workers from
// their own files (`new Worker(new URL('./worker.js', import.meta.url))`);
// QTX compiles everything into one index.js, so a worker is that same script
// started with a role: a small bootstrap (a Blob) sets self.__swRole, loads
// index.js with importScripts and runs main(), which sees no document and
// hands over to the role's entry (app.entrypoint).

interface

uses
  qtx.sysutils, sw.js;

// Start a worker running `role` (JS: new Worker(url, { type: 'module' })).
function SpawnWorker(const role: String): Variant;
// The role this script runs as in a worker ('' on the main thread / in Node).
function WorkerRole: String;
// Whether this script runs inside a worker.
function InWorker: Boolean;
// self.postMessage(msg[, transfer]) from inside a worker.
procedure PostToMain(msg: Variant); overload;
procedure PostToMain(msg, transfer: Variant); overload;
// self.onmessage = handler (e: the MessageEvent) inside a worker.
procedure OnMainMessage(handler: procedure(e: Variant));
// Where index.js is served from (absolute URL).
function ScriptUrl: String;

implementation

var
  FScriptUrl: String;

function ScriptUrl: String;
begin
  if FScriptUrl = '' then
    asm
      if (typeof document !== 'undefined' && document.currentScript && document.currentScript.src) @FScriptUrl = document.currentScript.src;
      else if (typeof location !== 'undefined') @FScriptUrl = new URL('index.js', location.href).href;
      else @FScriptUrl = 'index.js';
    end;
  result := FScriptUrl;
end;

function SpawnWorker(const role: String): Variant;
begin
  var url := ScriptUrl;
  // (written `main()` without the semicolon: the IDE strips the text `main();` from the emitted JS, string literals included)
  var src := 'self.__swRole = ' + JsonStringify(role) + ';' + #10 + 'importScripts(' + JsonStringify(url) + ');' + #10 + 'main()' + #10;
  asm
    const blob = new Blob([@src], { type: 'text/javascript' });
    @result = new Worker(URL.createObjectURL(blob), { name: @role });
  end;
end;

function WorkerRole: String;
begin
  // (an AudioWorklet's scope has no `self`: its bootstrap sets globalThis.__swRole)
  asm @result = (typeof self !== 'undefined' && self.__swRole) ? self.__swRole : (globalThis.__swRole || ''); end;
end;

function InWorker: Boolean;
begin
  asm @result = (typeof WorkerGlobalScope !== 'undefined' && typeof self !== 'undefined' && self instanceof WorkerGlobalScope); end;
end;

procedure PostToMain(msg: Variant);
begin
  asm self.postMessage(@msg); end;
end;

procedure PostToMain(msg, transfer: Variant);
begin
  asm self.postMessage(@msg, @transfer); end;
end;

procedure OnMainMessage(handler: procedure(e: Variant));
begin
  asm self.onmessage = @handler; end;
end;

end.
