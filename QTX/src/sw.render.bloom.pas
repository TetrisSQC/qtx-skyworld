unit sw.render.bloom;

// 1:1 port of NativeJS/src/render/bloom.js
// Bloom (post.wgsl fs_down / fs_up, render.rs): the frame is taken down
// through a chain of half-size mips with a small filter, then brought back up,
// each level added onto the one above it, so a bright point spreads into a
// wide soft glow. The tonemap (shaders.js POST) mixes a few percent of it
// over the frame, more at night. Six levels, the first at half size.
// The shader is sw.render.bloom_wgsl (generated; JS WGSL).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.webgpu, sw.render.bloom_wgsl;

const
  BLOOM_MIPS = 6;
  // renderer.js HDR (sw.render.renderer imports this unit, so the format is repeated here)
  BLOOM_HDR = 'rgba16float';

type
  TBloom = class
  public
    device, layout, pDown, pUp, sampler, tex: Variant;
    mips, down, up: Variant;
    // the glow, at half size, for the tonemap
    view: Variant;
    constructor Create(adevice: Variant);
    // New targets for a frame of w x h, read from `hdr`.
    procedure resize(w, h: Integer; hdr: Variant);
    procedure encode(enc: Variant);
  end;

implementation

constructor TBloom.Create(adevice: Variant);
begin
  device := adevice;
  var md := adevice.createShaderModule(ShaderDesc(BLOOM_WGSL, 'bloom'));
  layout := adevice.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'sampler', O(['type', 'filtering'])])])]));
  var pl := adevice.createPipelineLayout(O(['bindGroupLayouts', Arr([layout])]));
  var addB := O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'add']);
  pDown := adevice.createRenderPipeline(O(['label', 'bloom down', 'layout', pl, 'vertex', O(['module', md, 'entryPoint', 'vs']),
    'fragment', O(['module', md, 'entryPoint', 'down', 'targets', Arr([O(['format', BLOOM_HDR])])])]));
  pUp := adevice.createRenderPipeline(O(['label', 'bloom up', 'layout', pl, 'vertex', O(['module', md, 'entryPoint', 'vs']),
    'fragment', O(['module', md, 'entryPoint', 'up', 'targets', Arr([O(['format', BLOOM_HDR, 'blend', O(['color', addB, 'alpha', addB])])])])]));
  sampler := adevice.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge']));
  tex := JNull;
end;

procedure TBloom.resize(w, h: Integer; hdr: Variant);
begin
  var d := device;
  if Truthy(tex) then tex.destroy();
  var bw := Max(w div 2, 64);
  var bh := Max(h div 2, 64);
  var n := Min(BLOOM_MIPS, Floor(Log2F(Min(bw, bh))) + 1);
  tex := d.createTexture(O(['label', 'bloom', 'size', Arr([bw, bh]), 'format', BLOOM_HDR, 'mipLevelCount', n, 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  mips := NewArr;
  for var i := 0 to n - 1 do mips.push(tex.createView(O(['baseMipLevel', i, 'mipLevelCount', 1])));
  var lay := layout;
  var smp := sampler;
  var group := function (v: Variant): Variant
    begin
      result := d.createBindGroup(O(['layout', lay, 'entries', Arr([O(['binding', 0, 'resource', v]), O(['binding', 1, 'resource', smp])])]));
    end;
  down := NewArr;
  for var i := 0 to n - 1 do
    if i = 0 then down.push(group(hdr.createView())) else down.push(group(mips[i - 1]));
  up := NewArr;
  for var i := 0 to n - 1 do
    if i + 1 < n then up.push(group(mips[i + 1])) else up.push(JNull);
  view := mips[0];
end;

procedure bloomPass(enc, v: Variant; load: Boolean; pipe, group: Variant);
begin
  var op := 'clear';
  if load then op := 'load';
  var p := enc.beginRenderPass(O(['label', 'bloom', 'colorAttachments', Arr([O(['view', v, 'loadOp', op, 'storeOp', 'store', 'clearValue', Arr([0, 0, 0, 1])])])]));
  p.setPipeline(pipe);
  p.setBindGroup(0, group);
  p.draw(3);
  p.&end();
end;

procedure TBloom.encode(enc: Variant);
begin
  var n := ArrLen(mips);
  for var i := 0 to n - 1 do bloomPass(enc, mips[i], false, pDown, down[i]);
  for var i := n - 2 downto 0 do bloomPass(enc, mips[i], true, pUp, up[i]);
end;

end.
