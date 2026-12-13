import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

const [source, output, factor = '1', uvMode] = process.argv.slice(2);
if (!source || !output) throw new Error('Usage: node prepare-kenney-lods.mjs <kenney-box.glb> <output folder>');
const scale = Number(factor);
if (!Number.isFinite(scale) || scale < 0.25 || scale > 4) throw new Error('Échelle attendue entre 0,25 et 4');

const file = await readFile(source);
if (file.toString('ascii', 0, 4) !== 'glTF' || file.readUInt32LE(4) !== 2) throw new Error('GLB 2.0 attendu');
const jsonLength = file.readUInt32LE(12);
const model = JSON.parse(file.toString('utf8', 20, 20 + jsonLength));
const binary = Buffer.from(file.subarray(28 + jsonLength));
const [primitive] = model.meshes[0].primitives;

function floats(index, lanes) {
  const accessor = model.accessors[index];
  const view = model.bufferViews[accessor.bufferView];
  if (accessor.componentType !== 5126 || accessor.sparse) throw new Error('Accesseur Kenney inattendu');
  const start = (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0);
  const stride = view.byteStride ?? 4 * lanes;
  return Array.from({ length: accessor.count }, (_, i) => Array.from({ length: lanes }, (_, j) => binary.readFloatLE(start + i * stride + 4 * j)));
}

function bytesOf(index) {
  const { byteLength, byteOffset = 0 } = model.bufferViews[index];
  return binary.subarray(byteOffset, byteOffset + byteLength);
}

function makeGlb(json, data) {
  const jsonStart = Buffer.from(JSON.stringify(json));
  const aligned = (n) => Math.ceil(n / 4) * 4;
  const jsonSize = aligned(jsonStart.length);
  const binSize = aligned(data.length);
  const glb = Buffer.alloc(28 + jsonSize + binSize);
  glb.write('glTF');
  glb.writeUInt32LE(2, 4);
  glb.writeUInt32LE(glb.length, 8);
  glb.writeUInt32LE(jsonSize, 12);
  glb.write('JSON', 16);
  glb.fill(32, 20, 20 + jsonSize);
  jsonStart.copy(glb, 20);
  glb.writeUInt32LE(binSize, 20 + jsonSize);
  glb.write('BIN\0', 24 + jsonSize);
  data.copy(glb, 28 + jsonSize);
  return glb;
}

const positions = floats(primitive.attributes.POSITION, 3).map((point) => point.map((value) => value * scale));
const positionAccessor = model.accessors[primitive.attributes.POSITION];
const positionView = model.bufferViews[positionAccessor.bufferView];
const positionStart = (positionView.byteOffset ?? 0) + (positionAccessor.byteOffset ?? 0);
const positionStride = positionView.byteStride ?? 12;
for (const [i, point] of positions.entries()) {
  point.forEach((value, axis) => binary.writeFloatLE(value, positionStart + i * positionStride + 4 * axis));
}
const min = [0, 1, 2].map((axis) => Math.min(...positions.map((point) => point[axis])));
const max = [0, 1, 2].map((axis) => Math.max(...positions.map((point) => point[axis])));
positionAccessor.min = min;
positionAccessor.max = max;
const normals = floats(primitive.attributes.NORMAL, 3);
const originalUvs = floats(primitive.attributes.TEXCOORD_0, 2);
const uvs = uvMode === '--original-uv' ? originalUvs : originalUvs.map(([u, v]) => [(u * 512 - 288) / 160, (v * 512 - 384) / 128]);
const uvAccessor = model.accessors[primitive.attributes.TEXCOORD_0];
const uvView = model.bufferViews[uvAccessor.bufferView];
const uvStart = (uvView.byteOffset ?? 0) + (uvAccessor.byteOffset ?? 0);
const uvStride = uvView.byteStride ?? 8;
for (const [i, uv] of uvs.entries()) {
  binary.writeFloatLE(uv[0], uvStart + uvStride * i);
  binary.writeFloatLE(uv[1], uvStart + uvStride * i + 4);
}
uvAccessor.min = [0, 1].map((i) => Math.min(...uvs.map((uv) => uv[i])));
uvAccessor.max = [0, 1].map((i) => Math.max(...uvs.map((uv) => uv[i])));
const image = bytesOf(model.images[0].bufferView);
await mkdir(output, { recursive: true });
await writeFile(join(output, 'kenney-original.png'), image);
const material = { name: 'Kenney', pbrMetallicRoughness: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 1 } };
delete model.images;
delete model.textures;
delete model.samplers;
model.materials = [material];
await writeFile(join(output, 'box-near.glb'), makeGlb(model, binary));

const low = { position: [], normal: [], uv: [], index: [] };

for (let axis = 0; axis < 3; axis++) {
  const u = (axis + 1) % 3;
  const v = (axis + 2) % 3;
  for (const sign of [-1, 1]) {
    const facing = normals.map((normal) => normal[axis] * sign);
    const best = Math.max(...facing);
    const surface = positions.map((_, i) => i).filter((i) => facing[i] >= best - 0.015);
    const uv = [0, 1].map((lane) => surface.reduce((sum, i) => sum + uvs[i][lane], 0) / surface.length);
    const base = low.position.length / 3;
    for (const [a, b] of [[0, 0], [1, 0], [1, 1], [0, 1]]) {
      const p = [0, 0, 0];
      const normal = [0, 0, 0];
      p[axis] = sign < 0 ? min[axis] : max[axis];
      p[u] = a ? max[u] : min[u];
      p[v] = b ? max[v] : min[v];
      normal[axis] = sign;
      low.position.push(...p);
      low.normal.push(...normal);
      low.uv.push(...uv);
    }
    const triangles = sign > 0 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2];
    low.index.push(...triangles.map((i) => i + base));
  }
}

const chunks = [];
const views = [];
const accessors = [];
let offset = 0;
for (const [values, lanes, type] of [[low.position, 3, 'VEC3'], [low.normal, 3, 'VEC3'], [low.uv, 2, 'VEC2'], [low.index, 1, 'SCALAR']]) {
  const index = type === 'SCALAR';
  const size = index ? 2 : 4;
  const data = Buffer.alloc(values.length * size);
  for (const [i, value] of values.entries()) {
    if (index) data.writeUInt16LE(value, i * size);
    else data.writeFloatLE(value, i * size);
  }
  accessors.push({ bufferView: views.length, componentType: index ? 5123 : 5126, count: values.length / lanes, type });
  views.push({ buffer: 0, byteLength: data.length, byteOffset: offset });
  chunks.push(data);
  offset += data.length;
}
accessors[0].min = min;
accessors[0].max = max;
const distant = {
  asset: model.asset, scene: model.scene, scenes: model.scenes, nodes: model.nodes, materials: [material],
  meshes: [{ name: 'box-distant', primitives: [{ attributes: { POSITION: 0, NORMAL: 1, TEXCOORD_0: 2 }, indices: 3, material: 0 }] }],
  buffers: [{ byteLength: offset }], bufferViews: views, accessors,
};
await writeFile(join(output, 'box-distant.glb'), makeGlb(distant, Buffer.concat(chunks)));
console.log(`LOD de près : ${positions.length} sommets. LOD distant : ${low.index.length / 3} triangles.`);
