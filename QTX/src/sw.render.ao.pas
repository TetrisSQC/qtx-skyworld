unit sw.render.ao;

// 1:1 port of NativeJS/src/render/ao.js
// Ambient occlusion in screen space (after ao.wgsl: horizon-based, as
// ground-truth AO by Jimenez et al.): for each pixel a few directions
// through the distance buffer, the highest horizon in each bounding how much
// sky the surface sees. The search radius is a share of the distance, so
// streets, canopies and the cockpit all get contact shading at their own
// scale. Then a depth-aware blur, and the result darkens the HDR image
// (multiplied in by blending), before the clouds are laid over it.
//
// The web has no readable depth (multisampled, discarded): positions come
// from the resolved distance target (km, r16float) and the camera's rays.
// The shaders are sw.render.ao_wgsl (generated; JS AO, APPLY).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.webgpu, sw.render.renderer, sw.render.ao_wgsl;

type
  TAoLayer = class(TRenderLayer)
  public
    r: TRenderer;
    enabled: Boolean;
    strength: Float;
    distLayout, pAo, applyLayout, pApply, ubuf, tex, distTex, gDist, gApply: Variant;
    size: TIntArray;
    constructor Create(renderer: TRenderer);
    // (the targets follow the main pass's size)
    procedure ensureTargets(dist: Variant); // JS ensure (reserved)
    procedure post(enc, f, targets: Variant); override;
  end;

implementation

function texEntry(binding: Integer): Variant;
begin
  result := O(['binding', binding, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'unfilterable-float'])]);
end;

constructor TAoLayer.Create(renderer: TRenderer);
begin
  r := renderer;
  &label := 'AO';
  hasPost := true;
  enabled := true;
  strength := 0.8;
  var d := renderer.device;
  distLayout := d.createBindGroupLayout(O(['entries', Arr([texEntry(0)])]));
  var am := d.createShaderModule(ShaderDesc(AO_WGSL, 'ao'));
  pAo := d.createRenderPipeline(O([
    'label', 'ao',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([renderer.globalsLayout, distLayout])])),
    'vertex', O(['module', am, 'entryPoint', 'vs']),
    'fragment', O(['module', am, 'entryPoint', 'fs_ao', 'targets', Arr([O(['format', 'r8unorm'])])]),
    'primitive', O(['topology', 'triangle-list'])]));
  applyLayout := d.createBindGroupLayout(O(['entries', Arr([
    texEntry(0),
    texEntry(1),
    O(['binding', 2, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'uniform'])])])]));
  var pm := d.createShaderModule(ShaderDesc(AO_APPLY_WGSL, 'ao apply'));
  pApply := d.createRenderPipeline(O([
    'label', 'ao apply',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([applyLayout])])),
    'vertex', O(['module', pm, 'entryPoint', 'vs']),
    // multiplies what is there by the occlusion
    'fragment', O(['module', pm, 'entryPoint', 'fs', 'targets', Arr([O(['format', HDR, 'blend', O([
      'color', O(['srcFactor', 'zero', 'dstFactor', 'src', 'operation', 'add']),
      'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])])])])]),
    'primitive', O(['topology', 'triangle-list'])]));
  ubuf := d.createBuffer(BufferDesc(16, BU_UNIFORM or BU_COPY_DST));
  tex := JNull;
  distTex := JNull;
  size := [0, 0];
end;

procedure TAoLayer.ensureTargets(dist: Variant);
begin
  var w := Integer(dist.width); var h := Integer(dist.height);
  if Truthy(tex) and (size[0] = w) and (size[1] = h) and SameValue(distTex, dist) then exit;
  if Truthy(tex) then tex.destroy();
  var d := r.device;
  tex := d.createTexture(O(['size', Arr([w, h]), 'format', 'r8unorm', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING, 'label', 'ao']));
  size := [w, h];
  distTex := dist;
  gDist := d.createBindGroup(O(['layout', distLayout, 'entries', Arr([O(['binding', 0, 'resource', dist.createView()])])]));
  gApply := d.createBindGroup(O([
    'layout', applyLayout,
    'entries', Arr([
      O(['binding', 0, 'resource', tex.createView()]),
      O(['binding', 1, 'resource', dist.createView()]),
      BindBuffer(2, ubuf)])]));
end;

procedure TAoLayer.post(enc, f, targets: Variant);
begin
  if (not enabled) or (strength <= 0) then exit;
  var hdrT := targets.hdr; var distT := targets.dist;
  ensureTargets(distT);
  r.device.queue.writeBuffer(ubuf, 0, F32(Arr([strength, 0, 0, 0])));
  var a := enc.beginRenderPass(O(['label', 'ao', 'colorAttachments', Arr([O(['view', tex.createView(), 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', Arr([1, 1, 1, 1])])])]));
  a.setPipeline(pAo);
  a.setBindGroup(0, r.globalsGroup);
  a.setBindGroup(1, gDist);
  a.draw(3);
  a.&end();
  var b := enc.beginRenderPass(O(['label', 'ao apply', 'colorAttachments', Arr([O(['view', hdrT.createView(), 'loadOp', 'load', 'storeOp', 'store'])])]));
  b.setPipeline(pApply);
  b.setBindGroup(0, gApply);
  b.draw(3);
  b.&end();
end;

end.
