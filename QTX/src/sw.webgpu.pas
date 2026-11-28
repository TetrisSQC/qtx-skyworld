unit sw.webgpu;

// WebGPU from Pascal: the GPU objects (adapter, device, buffers, textures,
// pipelines, encoders) stay JS objects reached through Variant calls, exactly
// as the original calls them; the descriptors are JS objects built with the
// helpers below. The flag constants are fixed by the WebGPU specification.

interface

uses
  qtx.sysutils, sw.js;

const
  // GPUBufferUsage
  BU_MAP_READ = $0001; BU_MAP_WRITE = $0002; BU_COPY_SRC = $0004; BU_COPY_DST = $0008;
  BU_INDEX = $0010; BU_VERTEX = $0020; BU_UNIFORM = $0040; BU_STORAGE = $0080;
  BU_INDIRECT = $0100; BU_QUERY_RESOLVE = $0200;
  // GPUTextureUsage
  TU_COPY_SRC = $01; TU_COPY_DST = $02; TU_TEXTURE_BINDING = $04; TU_STORAGE_BINDING = $08; TU_RENDER_ATTACHMENT = $10;
  // GPUShaderStage
  SS_VERTEX = $1; SS_FRAGMENT = $2; SS_COMPUTE = $4;
  // GPUMapMode
  MM_READ = $1; MM_WRITE = $2;
  // GPUColorWrite
  CW_ALL = $F;

// navigator.gpu, or undefined
function NavGpu: Variant;
// { binding, resource: { buffer } }
function BindBuffer(binding: Integer; buffer: Variant): Variant;
// { binding, resource }
function BindRes(binding: Integer; resource: Variant): Variant;
// { size, usage } (label optional)
function BufferDesc(size, usage: Integer; lbl: String = ''): Variant;
// { label, layout: 'auto', compute: { module, entryPoint } }
function ComputeDesc(const lbl: String; module: Variant; const entry: String): Variant;
// { code, label }
function ShaderDesc(const code, lbl: String): Variant;

implementation

function NavGpu: Variant;
begin
  asm @result = (typeof navigator !== 'undefined') ? navigator.gpu : undefined; end;
end;

function BindBuffer(binding: Integer; buffer: Variant): Variant;
begin
  result := NewObj;
  result.binding := binding;
  var r := NewObj;
  r.buffer := buffer;
  result.resource := r;
end;

function BindRes(binding: Integer; resource: Variant): Variant;
begin
  result := NewObj;
  result.binding := binding;
  result.resource := resource;
end;

function BufferDesc(size, usage: Integer; lbl: String = ''): Variant;
begin
  result := NewObj;
  if lbl <> '' then result.&label := lbl;
  result.size := size;
  result.usage := usage;
end;

function ComputeDesc(const lbl: String; module: Variant; const entry: String): Variant;
begin
  result := NewObj;
  result.&label := lbl;
  result.layout := 'auto';
  var c := NewObj;
  c.module := module;
  c.entryPoint := entry;
  result.compute := c;
end;

function ShaderDesc(const code, lbl: String): Variant;
begin
  result := NewObj;
  result.code := code;
  result.&label := lbl;
end;

end.
