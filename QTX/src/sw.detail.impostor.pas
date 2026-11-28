unit sw.detail.impostor;

// 1:1 port of NativeJS/src/detail/impostor.js
// Tree impostors (after impostor.rs): pictures of every tree model at full
// detail, taken at start-up from IMP_VIEWS directions round it (level with
// the tree), side by side in one layer per model. Beyond the third level of
// detail a tree is a single camera-facing quad that blends the two nearest
// pictures and lights them from the stored albedo and normal (sw.detail.shaders
// TREES, the impostor branch).
//
// Each picture is stored premultiplied by its coverage (the multisampled
// bake is resolved over a transparent clear), so averaging, in the mip chain
// and between pictures, keeps colour and coverage consistent.
// The WGSL (BAKE, MIP) was converted by tools/tpl2pas.py; the GPU calls are a JS
// block in the order of the original (descriptors are data).

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  IMP_VIEWS = 8;
  IMP_CELL = 128;
  IMP_MIPS = 6;

// The picture size for each model (m): the whole tree fits, with a margin. dims: JS [{height, crownR}]
function impostorSizes(dims: Variant): TFloatArray;
// Bake the pictures: {texA (albedo, coverage), texB (normal, leaf), sizes}
function bakeImpostors(device, tVerts, tIdx, tm: Variant; TVW: Integer): Variant;
function IMP_BAKE_WGSL: String;
function IMP_MIP_WGSL: String;

implementation

const
  W = IMP_VIEWS * IMP_CELL;

var
  FIMP_BAKE_WGSL: String;

function IMP_BAKE_WGSL: String;
begin
  if FIMP_BAKE_WGSL = '' then
  begin
    var s := '';
    s := s + #10 + 'struct BU { k: vec4f }; // x = view angle (rad), y = picture size S (m)'#10 + '@group(0) @binding(0) var<uniform> U: BU;'#10 + 'struct VOut { @builtin(position) clip: vec4f, @location(0) col: vec4f, @location(1) n: vec3f, @location(2) ao: f32 };'#10 + '@vertex fn vs(@location(0) pos: vec3f, @location(1) nrm: vec4f, @location(2) col: vec4f, @location(3) aux: vec4f) -> VOut {'#10 + '  let a = U.k.x;'#10 + '  let S = U.k.y;'#10 + '  // the camera looks at the tree from (sin a, 0, cos a); its right is (cos a, 0, -sin a)'#10 + '  let dir = vec3f(sin(a), 0.0, cos(a));'#10 + '  let right = vec3f(cos(a), 0.0, -sin(a));'#10 + '  var o: VOut;'#10 + '  o.clip = vec4f(dot(pos, right) / (S * 0.5), pos.y / S * 2.0 - 1.0, 0.5 - dot(pos, dir) / (2.0 * S), 1.0);'#10 + '  o.col = col;'#10 + '  o.n = nrm.xyz;'#10 + '  o.ao = aux.x;'#10 + '  return o;'#10 + '}'#10 + 'struct FOut { @location(0) a: vec4f, @location(1) b: vec4f };'#10 + '@fragment fn fs(in: VOut) -> FOut {'#10 + '  var o: FOut;'#10 + '  // albedo (linear), a little darker where the crown hides it; the normal and the leaf flag'#10 + '  o.a = vec4f(in.col.rgb * in.col.rgb * (0.55 + 0.45 * in.ao), 1.0);'#10 + '  o.b = vec4f(normalize(in.n) * 0.5 + 0.5, in.col.a);'#10 + '  return o;'#10 + '}'#10;
    FIMP_BAKE_WGSL := s;
  end;
  result := FIMP_BAKE_WGSL;
end;

var
  FIMP_MIP_WGSL: String;

function IMP_MIP_WGSL: String;
begin
  if FIMP_MIP_WGSL = '' then
  begin
    var s := '';
    s := s + #10 + '@group(0) @binding(0) var srcA: texture_2d<f32>;'#10 + '@group(0) @binding(1) var srcB: texture_2d<f32>;'#10 + 'struct VOut { @builtin(position) pos: vec4f };'#10 + '@vertex fn vs(@builtin(vertex_index) i: u32) -> VOut {'#10 + '  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u)) * 2.0 - 1.0;'#10 + '  var o: VOut;'#10 + '  o.pos = vec4f(p, 0.0, 1.0);'#10 + '  return o;'#10 + '}'#10 + 'struct FOut { @location(0) a: vec4f, @location(1) b: vec4f };'#10 + '@fragment fn fs(in: VOut) -> FOut {'#10 + '  let q = vec2i(in.pos.xy) * 2;'#10 + '  var o: FOut;'#10 + '  o.a = (textureLoad(srcA, q, 0) + textureLoad(srcA, q + vec2i(1, 0), 0) + textureLoad(srcA, q + vec2i(0, 1), 0) + textureLoad(srcA, q + vec2i(1, 1), 0)) * 0.25;'#10 + '  o.b = (textureLoad(srcB, q, 0) + textureLoad(srcB, q + vec2i(1, 0), 0) + textureLoad(srcB, q + vec2i(0, 1), 0) + textureLoad(srcB, q + vec2i(1, 1), 0)) * 0.25;'#10 + '  return o;'#10 + '}'#10;
    FIMP_MIP_WGSL := s;
  end;
  result := FIMP_MIP_WGSL;
end;


function impostorSizes(dims: Variant): TFloatArray;
begin
  result := [];
  for var i := 0 to ArrLen(dims) - 1 do result.Add(Max(JNum(dims[i].height) * 1.04, JNum(dims[i].crownR) * 2.3));
end;

function bakeImpostors(device, tVerts, tIdx, tm: Variant; TVW: Integer): Variant;
begin
  var nTex := ArrLen(tm.full);
  var sizesV := impostorSizes(tm.dims);
  var tmV := tm;
  var bake := IMP_BAKE_WGSL; var mip := IMP_MIP_WGSL;
  var VIEWS := IMP_VIEWS; var CELL := IMP_CELL; var MIPS := IMP_MIPS; var WW := W;
  asm
    {
    const d = @device, n = @nTex, sizes = @sizesV, tm = @tmV, IMP_VIEWS = @VIEWS, IMP_CELL = @CELL, IMP_MIPS = @MIPS, W = @WW;
    const usage = GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING;
    const texA = d.createTexture({ size: [W, IMP_CELL, n], mipLevelCount: IMP_MIPS, format: "rgba8unorm", usage, label: "impostor albedo" });
    const texB = d.createTexture({ size: [W, IMP_CELL, n], mipLevelCount: IMP_MIPS, format: "rgba8unorm", usage, label: "impostor normal" });
    const msA = d.createTexture({ size: [W, IMP_CELL], sampleCount: 4, format: "rgba8unorm", usage: GPUTextureUsage.RENDER_ATTACHMENT });
    const msB = d.createTexture({ size: [W, IMP_CELL], sampleCount: 4, format: "rgba8unorm", usage: GPUTextureUsage.RENDER_ATTACHMENT });
    const depth = d.createTexture({ size: [W, IMP_CELL], sampleCount: 4, format: "depth24plus", usage: GPUTextureUsage.RENDER_ATTACHMENT });
    const mod = d.createShaderModule({ code: @bake, label: "impostor bake" });
    const bgl = d.createBindGroupLayout({ entries: [{ binding: 0, visibility: GPUShaderStage.VERTEX, buffer: { type: "uniform", hasDynamicOffset: true } }] });
    const pipe = d.createRenderPipeline({
      label: "impostor bake",
      layout: d.createPipelineLayout({ bindGroupLayouts: [bgl] }),
      vertex: {
        module: mod,
        entryPoint: "vs",
        buffers: [{
          arrayStride: (@TVW) * 4,
          attributes: [
            { shaderLocation: 0, offset: 0, format: "float32x3" },
            { shaderLocation: 1, offset: 12, format: "snorm8x4" },
            { shaderLocation: 2, offset: 16, format: "unorm8x4" },
            { shaderLocation: 3, offset: 20, format: "unorm8x4" },
          ],
        }],
      },
      fragment: { module: mod, entryPoint: "fs", targets: [{ format: "rgba8unorm" }, { format: "rgba8unorm" }] },
      primitive: { topology: "triangle-list", cullMode: "none" },
      depthStencil: { format: "depth24plus", depthWriteEnabled: true, depthCompare: "less" },
      multisample: { count: 4 },
    });
    // one uniform per (model, view), 256 bytes apart
    const ubuf = d.createBuffer({ size: n * IMP_VIEWS * 256, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    const u = new Float32Array((n * IMP_VIEWS * 256) / 4);
    for (let m = 0; m < n; m++)
      for (let k = 0; k < IMP_VIEWS; k++) {
        const o = ((m * IMP_VIEWS + k) * 256) / 4;
        u[o] = (k / IMP_VIEWS) * Math.PI * 2;
        u[o + 1] = sizes[m];
      }
    d.queue.writeBuffer(ubuf, 0, u);
    const group = d.createBindGroup({ layout: bgl, entries: [{ binding: 0, resource: { buffer: ubuf, size: 16 } }] });
    const enc = d.createCommandEncoder();
    for (let m = 0; m < n; m++) {
      const mesh = tm.full[m];
      const view = (t, mip) => t.createView({ dimension: "2d", baseArrayLayer: m, arrayLayerCount: 1, baseMipLevel: mip, mipLevelCount: 1 });
      const p = enc.beginRenderPass({
        label: "impostor bake",
        colorAttachments: [
          { view: msA.createView(), resolveTarget: view(texA, 0), loadOp: "clear", storeOp: "discard", clearValue: [0, 0, 0, 0] },
          { view: msB.createView(), resolveTarget: view(texB, 0), loadOp: "clear", storeOp: "discard", clearValue: [0, 0, 0, 0] },
        ],
        depthStencilAttachment: { view: depth.createView(), depthLoadOp: "clear", depthStoreOp: "discard", depthClearValue: 1 },
      });
      p.setPipeline(pipe);
      p.setVertexBuffer(0, @tVerts);
      p.setIndexBuffer(@tIdx, "uint32");
      for (let k = 0; k < IMP_VIEWS; k++) {
        p.setViewport(k * IMP_CELL, 0, IMP_CELL, IMP_CELL, 0, 1);
        p.setBindGroup(0, group, [(m * IMP_VIEWS + k) * 256]);
        p.drawIndexed(mesh.count, 1, mesh.first, mesh.base, 0);
      }
      p["end"]();
    }
    // the mip chain: each level the average of four texels of the one above
    const mm = d.createShaderModule({ code: @mip, label: "impostor mips" });
    const mipPipe = d.createRenderPipeline({
      label: "impostor mips",
      layout: "auto",
      vertex: { module: mm, entryPoint: "vs" },
      fragment: { module: mm, entryPoint: "fs", targets: [{ format: "rgba8unorm" }, { format: "rgba8unorm" }] },
      primitive: { topology: "triangle-list" },
    });
    for (let m = 0; m < n; m++)
      for (let l = 1; l < IMP_MIPS; l++) {
        const view = (t, mip) => t.createView({ dimension: "2d", baseArrayLayer: m, arrayLayerCount: 1, baseMipLevel: mip, mipLevelCount: 1 });
        const g = d.createBindGroup({ layout: mipPipe.getBindGroupLayout(0), entries: [{ binding: 0, resource: view(texA, l - 1) }, { binding: 1, resource: view(texB, l - 1) }] });
        const p = enc.beginRenderPass({ colorAttachments: [{ view: view(texA, l), loadOp: "clear", storeOp: "store", clearValue: [0, 0, 0, 0] }, { view: view(texB, l), loadOp: "clear", storeOp: "store", clearValue: [0, 0, 0, 0] }] });
        p.setPipeline(mipPipe);
        p.setBindGroup(0, g);
        p.draw(3);
        p["end"]();
      }
    d.queue.submit([enc.finish()]);
    for (const t of [msA, msB, depth]) t.destroy();
    ubuf.destroy();
    @result = { texA, texB, sizes };
    }
  end;
end;

end.
