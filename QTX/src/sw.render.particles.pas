unit sw.render.particles;

// 1:1 port of NativeJS/src/render/particles.js
// Fire, smoke, sparks, dust and spray (the web's stand-in for Rust's particle
// lists and its fire simulation, fluid.rs): soft camera-facing sprites in
// the main pass, depth tested against the scene. One pipeline with
// premultiplied alpha: smoke, dust and spray cover what is behind them,
// flame and sparks only add light (alpha 0). Drawn far to near.
// The shader is sw.render.particles_wgsl (generated).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.webgpu, sw.render.renderer, sw.render.particles_wgsl, sw.particles;

type
  TParticleLayer = class(TRenderLayer)
  public
    r: TRenderer;
    parts: TParticles;
    enabled: Boolean;
    n, cap: Integer;
    buf, data, uLayout, ubuf, group, pipe: Variant;
    constructor Create(renderer: TRenderer; aparts: TParticles);
    procedure prepare(f: Variant); override;
    procedure drawTransparent(pass, f: Variant); override;
  end;

implementation

const
  // floats per particle on the GPU
  IV = 12;

constructor TParticleLayer.Create(renderer: TRenderer; aparts: TParticles);
begin
  r := renderer;
  parts := aparts;
  &label := 'Partikel';
  hasPrepare := true;
  hasDrawTransparent := true;
  enabled := true;
  n := 0;
  cap := 0;
  buf := JNull;
  data := F32(0);
  var d := renderer.device;
  uLayout := d.createBindGroupLayout(O(['entries', Arr([O(['binding', 0, 'visibility', SS_VERTEX or SS_FRAGMENT, 'buffer', O(['type', 'uniform'])])])]));
  ubuf := d.createBuffer(BufferDesc(32, BU_UNIFORM or BU_COPY_DST));
  group := d.createBindGroup(O(['layout', uLayout, 'entries', Arr([BindBuffer(0, ubuf)])]));
  var &mod := d.createShaderModule(ShaderDesc(PARTICLES_WGSL, 'particles'));
  var blend := O(['color', O(['srcFactor', 'one', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add']), 'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])]);
  pipe := d.createRenderPipeline(O([
    'label', 'particles',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([renderer.globalsLayout, uLayout])])),
    'vertex', O([
      'module', &mod,
      'entryPoint', 'vs',
      'buffers', Arr([O([
        'arrayStride', IV * 4,
        'stepMode', 'instance',
        'attributes', Arr([
          O(['shaderLocation', 0, 'offset', 0, 'format', 'float32x4']),
          O(['shaderLocation', 1, 'offset', 16, 'format', 'float32x4']),
          O(['shaderLocation', 2, 'offset', 32, 'format', 'float32x4'])])])])]),
    'fragment', O(['module', &mod, 'entryPoint', 'fs', 'targets', Arr([O(['format', HDR, 'blend', blend]), O(['format', MAIN_TARGETS[1].format, 'writeMask', 0])])]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH, 'depthWriteEnabled', false, 'depthCompare', 'greater']),
    'multisample', O(['count', MSAA])]));
end;

procedure TParticleLayer.prepare(f: Variant);
begin
  var L := parts.list;
  n := 0;
  if (not enabled) or (ArrLen(L) = 0) then exit;
  var cam := TVec(f.cam);
  // far to near
  var items := NewArr;
  for var i := 0 to ArrLen(L) - 1 do
  begin
    var p := L[i];
    var x := JNum(p.pos[0]) - cam[0]; var y := JNum(p.pos[1]) - cam[1]; var z := JNum(p.pos[2]) - cam[2];
    var d2 := x * x + y * y + z * z;
    if d2 < RT(25000) * 25000 then items.push(Arr([d2, p, x, y, z]));
  end;
  items.sort(lambda (a, b: Variant): Float => JNum(b[0]) - JNum(a[0]));
  var cnt := ArrLen(items);
  if cnt = 0 then exit;
  if ArrLen(data) < cnt * IV then data := F32(Ceil(cnt * 1.5) * IV);
  var a := data;
  for var i := 0 to cnt - 1 do
  begin
    var it := items[i];
    var p := it[1];
    var t := JNum(p.age) / JNum(p.life);
    var o := i * IV;
    a[o] := it[2];
    a[o + 1] := it[3];
    a[o + 2] := it[4];
    a[o + 3] := JNum(p.s0) + (JNum(p.s1) - JNum(p.s0)) * Sqrt(t);
    a[o + 4] := p.col[0];
    a[o + 5] := p.col[1];
    a[o + 6] := p.col[2];
    a[o + 7] := p.heat;
    a[o + 8] := p.kind;
    a[o + 9] := t;
    a[o + 10] := p.seed;
    a[o + 11] := p.alpha;
  end;
  var d := r.device;
  if cap < cnt then
  begin
    if Truthy(buf) then buf.destroy();
    cap := Ceil(cnt * 1.5);
    buf := d.createBuffer(BufferDesc(cap * IV * 4, BU_VERTEX or BU_COPY_DST));
  end;
  d.queue.writeBuffer(buf, 0, a, 0, cnt * IV);
  var rr := Hypot3(cam[0], cam[1], cam[2]);
  var up: TVec := [cam[0] / rr, cam[1] / rr, cam[2] / rr];
  var hl := Hypot2(up[0], up[1]);
  var east: TVec;
  if hl > 1e-6 then east := [-up[1] / hl, up[0] / hl, 0] else east := [1.0, 0.0, 0.0];
  var fov: Float := JNum(Coalesce(f.fovY, 1));
  var pixel := (2 * Tan(fov / 2)) / Max(r.size[1], 1);
  d.queue.writeBuffer(ubuf, 0, F32(Arr([east[0], east[1], east[2], 0, pixel, 0, 0, 0])));
  n := cnt;
end;

procedure TParticleLayer.drawTransparent(pass, f: Variant);
begin
  if n = 0 then exit;
  pass.setPipeline(pipe);
  pass.setBindGroup(1, group);
  pass.setVertexBuffer(0, buf);
  pass.draw(6, n);
end;

end.
