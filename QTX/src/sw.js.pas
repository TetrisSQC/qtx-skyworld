unit sw.js;

// JavaScript runtime bridge for the SkyWorld port.
// Globals (window, document, navigator, ...) as late-bound Variants, the JS
// Math functions the RTL lacks, and helpers for JS semantics that have no
// direct Pascal spelling (??, truthiness, undefined, %, typed arrays, Map/Set).

interface

uses
  qtx.sysutils;

type
  TJSFunc = Variant;

// ---------------------------------------------------------------- globals
function JWin: Variant;          // window (or globalThis in workers)
function JDoc: Variant;          // document
function JNav: Variant;          // navigator
function JGlobal: Variant;       // globalThis
function JConsole: Variant;
function JMathObj: Variant;
function JJSON: Variant;
function JObjectCtor: Variant;   // Object
function JArrayCtor: Variant;    // Array
function JNumberCtor: Variant;   // Number
function JPromiseCtor: Variant;  // Promise
function JDateCtor: Variant;     // Date
function HasDOM: Boolean;        // running on the main thread with a document

function PerfNow: Float;         // performance.now()
function DateNow: Float;         // Date.now()
function LocalStore: Variant;    // localStorage or null

function JsonParse(const s: String): Variant;
function JsonStringify(v: Variant): String; overload;
function JsonStringify(v: Variant; replacer: Variant; space: Variant): String; overload;

procedure ConsoleLog(v: Variant);
procedure ConsoleWarn(v: Variant);
procedure ConsoleError(v: Variant);

// ---------------------------------------------------------------- values
function Undefined: Variant;
function JNull: Variant;
function IsUndef(v: Variant): Boolean;       // v === undefined
function IsNullish(v: Variant): Boolean;     // v == null
function Truthy(v: Variant): Boolean;        // !!v
function Coalesce(v, dflt: Variant): Variant; // v ?? dflt
function OrElse(v, dflt: Variant): Variant;   // v || dflt
function S2(const a, b: String): TStrArray;     // [a, b] (nested string literals are static arrays)
function NewObj: Variant;                     // {}
// a JS object from key/value pairs: O(['a', 1, 'b', x]) is { a: 1, b: x }
function O(const kv: array of Variant): Variant;
function Arr(const a: array of Variant): Variant; // [a, b, ...] as a JS array
function Frozen(v: Variant): Variant;            // Object.freeze(v)
function NewArr: Variant;                     // []
function NewMap: Variant;                     // new Map()
function NewSet: Variant;                     // new Set()
function NewWeakMap: Variant;                 // new WeakMap()
function ObjKeys(v: Variant): TStrArray;
function ObjAssign(target, src: Variant): Variant;
function JTypeOf(v: Variant): String;
function JStr(v: Variant): String;            // String(v)
function JNum(v: Variant): Float;             // Number(v)
function ParseFloatJS(const s: String): Float;
function ParseIntJS(const s: String; radix: Integer = 10): Integer;
function IsArrayJS(v: Variant): Boolean;
function InstanceOf(v, ctor: Variant): Boolean;
function SameValue(a, b: Variant): Boolean;   // a === b
function ArrLen(v: Variant): Integer;          // v.length
function Fixed(x: Float; digits: Integer): String; // x.toFixed(digits)
function PadStart(const s: String; n: Integer; const pad: String): String;
function NewFunc(const args, body: String): Variant; // new Function(...)
procedure JSThrow(const msg: String);               // throw new Error(msg)
procedure JSRethrow(e: Variant);                    // throw e
// JS e.message of a caught exception (a native JS error arrives as 'SyntaxError, ' + message)
function ErrText(e: Exception): String;
function CallFn(fn: Variant; a: Variant): Variant; overload;    // fn(a)
function CallFn(fn: Variant; a, b: Variant): Variant; overload; // fn(a, b)
function CallFn(fn: Variant): Variant; overload;                // fn()

// ---------------------------------------------------------------- math
function Hypot2(a, b: Float): Float;    // Math.hypot (the RTL Hypot is sqrt(x*x+y*y): other rounding)
function Hypot3(a, b, c: Float): Float;
function SinhF(x: Float): Float;
function CoshF(x: Float): Float;
function TanhF(x: Float): Float;
function AsinhF(x: Float): Float;
function Log2F(x: Float): Float;
function Log10F(x: Float): Float;
function CbrtF(x: Float): Float;
function Pow(a, b: Float): Float;
function FMod(a, b: Float): Float;            // JS a % b
function RemEuclid(a, b: Float): Float;       // ((a % b) + b) % b
function MathSign(x: Float): Float;
function MathRound(x: Float): Float;          // JS Math.round (half up)
function MathFloor(x: Float): Float;          // Math.floor as float (no int range)
function MathCeil(x: Float): Float;
function MathTrunc(x: Float): Float;
function IsFiniteJS(x: Variant): Boolean;
function IsNaNJS(x: Variant): Boolean;
function NaN: Float;
function Inf: Float;
function MaxSafe: Float;
function Fround(x: Float): Float;
function Imul(a, b: Integer): Integer;
function Rand: Float;                         // Math.random()
function MinArr(const a: array of Float): Float;
function MaxArr(const a: array of Float): Float;
function Shr32(a, b: Integer): Integer;       // a >>> b
function Sar32(a, b: Integer): Integer;       // a >> b
function ToU32(a: Variant): Integer;          // a >>> 0
function ToI32(a: Variant): Integer;          // a | 0

// ---------------------------------------------------------------- typed arrays
function F32(n: Integer): Variant; overload;
function F32(const src: Variant): Variant; overload;
function F64(n: Integer): Variant;
function U8(n: Integer): Variant; overload;
function U8(const src: Variant): Variant; overload;
function U16(n: Integer): Variant; overload;
function U16(const src: Variant): Variant; overload;
function U32(n: Integer): Variant; overload;
function U32(const src: Variant): Variant; overload;
function I16(n: Integer): Variant;
function I32(n: Integer): Variant;
function I8(n: Integer): Variant;
function F32View(buf: Variant; off, len: Integer): Variant;
function U8View(buf: Variant; off, len: Integer): Variant;
function NewDataView(buf: Variant): Variant;
function NewArrayBuffer(n: Integer): Variant;

// ---------------------------------------------------------------- async
function SetTimeout(cb: procedure; ms: Float): Variant;
procedure ClearTimeout(h: Variant);
function RAF(cb: procedure(t: Float)): Variant;
function Resolved(v: Variant): Variant;      // Promise.resolve(v)
function NewPromise(executor: procedure(resolve, reject: Variant)): Variant;
function PromiseAll(list: Variant): Variant;
function JFetch(url: Variant): Variant; overload;
function JFetch(url, init: Variant): Variant; overload;
// Fetch a (possibly gzip-compressed) text file: Promise of the string. The
// server may already have decoded it (Content-Encoding: gzip). Errors read
// "<what>: <status>" as in the JS loaders.
function FetchGzText(const url, what: String): Variant;

implementation

function JWin: Variant;
begin
  asm @result = (typeof window !== 'undefined') ? window : globalThis; end;
end;

function JDoc: Variant;
begin
  asm @result = (typeof document !== 'undefined') ? document : null; end;
end;

function JNav: Variant;
begin
  asm @result = (typeof navigator !== 'undefined') ? navigator : {}; end;
end;

function JGlobal: Variant;
begin
  asm @result = globalThis; end;
end;

function JConsole: Variant;
begin
  asm @result = console; end;
end;

function JMathObj: Variant;
begin
  asm @result = Math; end;
end;

function JJSON: Variant;
begin
  asm @result = JSON; end;
end;

function JObjectCtor: Variant;
begin
  asm @result = Object; end;
end;

function JArrayCtor: Variant;
begin
  asm @result = Array; end;
end;

function JNumberCtor: Variant;
begin
  asm @result = Number; end;
end;

function JPromiseCtor: Variant;
begin
  asm @result = Promise; end;
end;

function JDateCtor: Variant;
begin
  asm @result = Date; end;
end;

function HasDOM: Boolean;
begin
  asm @result = (typeof document !== 'undefined'); end;
end;

function PerfNow: Float;
begin
  asm @result = performance.now(); end;
end;

function DateNow: Float;
begin
  asm @result = Date.now(); end;
end;

function LocalStore: Variant;
begin
  asm try { @result = (typeof localStorage !== 'undefined') ? localStorage : null; } catch (e) { @result = null; } end;
end;

function JsonParse(const s: String): Variant;
begin
  asm @result = JSON.parse(@s); end;
end;

function JsonStringify(v: Variant): String;
begin
  asm @result = JSON.stringify(@v); end;
end;

function JsonStringify(v: Variant; replacer: Variant; space: Variant): String;
begin
  asm @result = JSON.stringify(@v, @replacer, @space); end;
end;

procedure ConsoleLog(v: Variant);
begin
  asm console.log(@v); end;
end;

procedure ConsoleWarn(v: Variant);
begin
  asm console.warn(@v); end;
end;

procedure ConsoleError(v: Variant);
begin
  asm console.error(@v); end;
end;

// ---------------------------------------------------------------- values

function Undefined: Variant;
begin
  asm @result = undefined; end;
end;

function JNull: Variant;
begin
  asm @result = null; end;
end;

function IsUndef(v: Variant): Boolean;
begin
  asm @result = (@v === undefined); end;
end;

function IsNullish(v: Variant): Boolean;
begin
  asm @result = (@v == null); end;
end;

function Truthy(v: Variant): Boolean;
begin
  asm @result = !!@v; end;
end;

function Coalesce(v, dflt: Variant): Variant;
begin
  asm @result = (@v ?? @dflt); end;
end;

function OrElse(v, dflt: Variant): Variant;
begin
  asm @result = (@v || @dflt); end;
end;

function S2(const a, b: String): TStrArray;
begin
  result := [a, b];
end;

function O(const kv: array of Variant): Variant;
begin
  result := NewObj;
  var i := 0;
  while i + 1 < kv.Length do
  begin
    result[JStr(kv[i])] := kv[i + 1];
    i := i + 2;
  end;
end;

function NewObj: Variant;
begin
  asm @result = {}; end;
end;

function Arr(const a: array of Variant): Variant;
begin
  asm @result = Array.from(@a); end;
end;

function Frozen(v: Variant): Variant;
begin
  asm @result = Object.freeze(@v); end;
end;

function NewArr: Variant;
begin
  asm @result = []; end;
end;

function NewMap: Variant;
begin
  asm @result = new Map(); end;
end;

function NewSet: Variant;
begin
  asm @result = new Set(); end;
end;

function NewWeakMap: Variant;
begin
  asm @result = new WeakMap(); end;
end;

function ObjKeys(v: Variant): TStrArray;
begin
  asm @result = Object.keys(@v); end;
end;

function ObjAssign(target, src: Variant): Variant;
begin
  asm @result = Object.assign(@target, @src); end;
end;

function JTypeOf(v: Variant): String;
begin
  asm @result = typeof @v; end;
end;

function JStr(v: Variant): String;
begin
  asm @result = String(@v); end;
end;

function JNum(v: Variant): Float;
begin
  asm @result = Number(@v); end;
end;

function ParseFloatJS(const s: String): Float;
begin
  asm @result = parseFloat(@s); end;
end;

function ParseIntJS(const s: String; radix: Integer = 10): Integer;
begin
  asm @result = parseInt(@s, @radix); end;
end;

function IsArrayJS(v: Variant): Boolean;
begin
  asm @result = Array.isArray(@v); end;
end;

function InstanceOf(v, ctor: Variant): Boolean;
begin
  asm @result = (@v instanceof @ctor); end;
end;

function SameValue(a, b: Variant): Boolean;
begin
  asm @result = (@a === @b); end;
end;

function ArrLen(v: Variant): Integer;
begin
  asm @result = (@v == null) ? 0 : (@v).length; end;
end;

function Fixed(x: Float; digits: Integer): String;
begin
  asm @result = Number(@x).toFixed(@digits); end;
end;

function PadStart(const s: String; n: Integer; const pad: String): String;
begin
  asm @result = String(@s).padStart(@n, @pad); end;
end;

function NewFunc(const args, body: String): Variant;
begin
  asm @result = new Function(@args, @body); end;
end;

procedure JSThrow(const msg: String);
begin
  asm throw new Error(@msg); end;
end;

function ErrText(e: Exception): String;
begin
  var m := e.Message;
  asm @result = String(@m).replace(/^[A-Za-z]*Error, /, ''); end;
end;

procedure JSRethrow(e: Variant);
begin
  asm throw @e; end;
end;

function CallFn(fn: Variant; a: Variant): Variant;
begin
  asm @result = (@fn)(@a); end;
end;

function CallFn(fn: Variant; a, b: Variant): Variant;
begin
  asm @result = (@fn)(@a, @b); end;
end;

function CallFn(fn: Variant): Variant;
begin
  asm @result = (@fn)(); end;
end;

// ---------------------------------------------------------------- math

function Hypot2(a, b: Float): Float;
begin
  asm @result = Math.hypot(@a, @b); end;
end;

function Hypot3(a, b, c: Float): Float;
begin
  asm @result = Math.hypot(@a, @b, @c); end;
end;

function SinhF(x: Float): Float;
begin
  asm @result = Math.sinh(@x); end;
end;

function CoshF(x: Float): Float;
begin
  asm @result = Math.cosh(@x); end;
end;

function TanhF(x: Float): Float;
begin
  asm @result = Math.tanh(@x); end;
end;

function AsinhF(x: Float): Float;
begin
  asm @result = Math.asinh(@x); end;
end;

function Log2F(x: Float): Float;
begin
  asm @result = Math.log2(@x); end;
end;

function Log10F(x: Float): Float;
begin
  asm @result = Math.log10(@x); end;
end;

function CbrtF(x: Float): Float;
begin
  asm @result = Math.cbrt(@x); end;
end;

function Pow(a, b: Float): Float;
begin
  asm @result = Math.pow(@a, @b); end;
end;

function FMod(a, b: Float): Float;
begin
  asm @result = @a % @b; end;
end;

function RemEuclid(a, b: Float): Float;
begin
  asm @result = ((@a % @b) + @b) % @b; end;
end;

function MathSign(x: Float): Float;
begin
  asm @result = Math.sign(@x); end;
end;

function MathRound(x: Float): Float;
begin
  asm @result = Math.round(@x); end;
end;

function MathFloor(x: Float): Float;
begin
  asm @result = Math.floor(@x); end;
end;

function MathCeil(x: Float): Float;
begin
  asm @result = Math.ceil(@x); end;
end;

function MathTrunc(x: Float): Float;
begin
  asm @result = Math.trunc(@x); end;
end;

function IsFiniteJS(x: Variant): Boolean;
begin
  asm @result = Number.isFinite(@x); end;
end;

function IsNaNJS(x: Variant): Boolean;
begin
  asm @result = Number.isNaN(@x); end;
end;

function NaN: Float;
begin
  asm @result = NaN; end;
end;

function Inf: Float;
begin
  asm @result = Infinity; end;
end;

function MaxSafe: Float;
begin
  asm @result = Number.MAX_SAFE_INTEGER; end;
end;

function Fround(x: Float): Float;
begin
  asm @result = Math.fround(@x); end;
end;

function Imul(a, b: Integer): Integer;
begin
  asm @result = Math.imul(@a, @b); end;
end;

function Rand: Float;
begin
  asm @result = Math.random(); end;
end;

function MinArr(const a: array of Float): Float;
begin
  asm @result = Math.min.apply(null, @a); end;
end;

function MaxArr(const a: array of Float): Float;
begin
  asm @result = Math.max.apply(null, @a); end;
end;

function Shr32(a, b: Integer): Integer;
begin
  asm @result = @a >>> @b; end;
end;

function Sar32(a, b: Integer): Integer;
begin
  asm @result = @a >> @b; end;
end;

function ToU32(a: Variant): Integer;
begin
  asm @result = @a >>> 0; end;
end;

function ToI32(a: Variant): Integer;
begin
  asm @result = @a | 0; end;
end;

// ---------------------------------------------------------------- typed arrays

function F32(n: Integer): Variant;
begin
  asm @result = new Float32Array(@n); end;
end;

function F32(const src: Variant): Variant;
begin
  asm @result = new Float32Array(@src); end;
end;

function F64(n: Integer): Variant;
begin
  asm @result = new Float64Array(@n); end;
end;

function U8(n: Integer): Variant;
begin
  asm @result = new Uint8Array(@n); end;
end;

function U8(const src: Variant): Variant;
begin
  asm @result = new Uint8Array(@src); end;
end;

function U16(n: Integer): Variant;
begin
  asm @result = new Uint16Array(@n); end;
end;

function U16(const src: Variant): Variant;
begin
  asm @result = new Uint16Array(@src); end;
end;

function U32(n: Integer): Variant;
begin
  asm @result = new Uint32Array(@n); end;
end;

function U32(const src: Variant): Variant;
begin
  asm @result = new Uint32Array(@src); end;
end;

function I16(n: Integer): Variant;
begin
  asm @result = new Int16Array(@n); end;
end;

function I32(n: Integer): Variant;
begin
  asm @result = new Int32Array(@n); end;
end;

function I8(n: Integer): Variant;
begin
  asm @result = new Int8Array(@n); end;
end;

function F32View(buf: Variant; off, len: Integer): Variant;
begin
  asm @result = new Float32Array(@buf, @off, @len); end;
end;

function U8View(buf: Variant; off, len: Integer): Variant;
begin
  asm @result = new Uint8Array(@buf, @off, @len); end;
end;

function NewDataView(buf: Variant): Variant;
begin
  asm @result = new DataView(@buf); end;
end;

function NewArrayBuffer(n: Integer): Variant;
begin
  asm @result = new ArrayBuffer(@n); end;
end;

// ---------------------------------------------------------------- async

function SetTimeout(cb: procedure; ms: Float): Variant;
begin
  asm @result = setTimeout(@cb, @ms); end;
end;

procedure ClearTimeout(h: Variant);
begin
  asm clearTimeout(@h); end;
end;

function RAF(cb: procedure(t: Float)): Variant;
begin
  asm @result = requestAnimationFrame(@cb); end;
end;

function Resolved(v: Variant): Variant;
begin
  asm @result = Promise.resolve(@v); end;
end;

function NewPromise(executor: procedure(resolve, reject: Variant)): Variant;
begin
  asm @result = new Promise(@executor); end;
end;

function PromiseAll(list: Variant): Variant;
begin
  asm @result = Promise.all(@list); end;
end;

function JFetch(url: Variant): Variant;
begin
  asm @result = fetch(@url); end;
end;

function JFetch(url, init: Variant): Variant;
begin
  asm @result = fetch(@url, @init); end;
end;

function FetchGzText(const url, what: String): Variant;
begin
  result := JFetch(url).then(function (res: Variant): Variant
    begin
      if not Truthy(res.ok) then JSThrow(what + ': ' + JStr(res.status));
      result := res.arrayBuffer();
    end).then(function (ab: Variant): Variant
    begin
      asm
        const buf = new Uint8Array(@ab);
        if (buf[0] === 0x1f && buf[1] === 0x8b) {
          const ds = new Blob([buf]).stream().pipeThrough(new DecompressionStream('gzip'));
          @result = new Response(ds).text();
        } else @result = new TextDecoder().decode(buf);
      end;
    end);
end;

end.