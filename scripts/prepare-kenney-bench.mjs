import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

const [crate, bucket, sign, output] = process.argv.slice(2);
if (!crate || !bucket || !sign || !output) throw new Error('Usage: node prepare-kenney-bench.mjs <crate.glb> <bucket.glb> <sign.glb> <output>');

const materials = [{ name: 'Kenney', pbrMetallicRoughness: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 1 } }];

async function load(path, offset) {
  const file = await readFile(path);
  if (file.toString('ascii', 0, 4) !== 'glTF' || file.readUInt32LE(4) !== 2) throw new Error(`GLB 2.0 attendu : ${path}`);
  const size = file.readUInt32LE(12);
  const doc = JSON.parse(file.toString('utf8', 20, 20 + size));
  const bin = file.subarray(28 + size);
  const [mesh] = doc.meshes;
  if (doc.meshes.length !== 1 || mesh.primitives.length !== 1) throw new Error(`Une primitive est attendue : ${path}`);
  if (doc.nodes.some((node) => node.rotation || node.scale || node.translation || node.matrix)) throw new Error(`Transformation à appliquer : ${path}`);
  const [primitive] = mesh.primitives;

  function readFloats(index, lanes) {
    const accessor = doc.accessors[index];
    const view = doc.bufferViews[accessor.bufferView];
    if (accessor.componentType !== 5126 || accessor.sparse) throw new Error('Canal flottant attendu');
    const stride = view.byteStride ?? 4 * lanes;
    const start = (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0);
    return Array.from({ length: accessor.count }, (_, i) => Array.from({ length: lanes }, (_, j) => bin.readFloatLE(start + stride * i + 4 * j)));
  }

  const pos = readFloats(primitive.attributes.POSITION, 3);
  const nor = readFloats(primitive.attributes.NORMAL, 3);
  const tan = readFloats(primitive.attributes.TANGENT, 4);
  const uv = readFloats(primitive.attributes.TEXCOORD_0, 2);
  const vertices = pos.map(([x, y, z], i) => [x + offset, y, z, ...nor[i], ...tan[i], ...uv[i]]);
  const idx = doc.accessors[primitive.indices];
  const indexSize = { 5121: 1, 5123: 2, 5125: 4 }[idx.componentType];
  if (!indexSize || idx.sparse || idx.count % 3 !== 0) throw new Error('Indices de triangles non signés attendus');
  const view = doc.bufferViews[idx.bufferView];
  const startIndex = (view.byteOffset ?? 0) + (idx.byteOffset ?? 0);
  const indices = Array.from({ length: idx.count }, (_, i) => bin.readUIntLE(startIndex + i * indexSize, indexSize));
  if (indices.some((index) => index >= vertices.length)) throw new Error('Indice de sommet invalide');
  const image = doc.bufferViews[doc.images[0].bufferView];
  const start = image.byteOffset ?? 0;
  return { vertices, indices, atlas: bin.subarray(start, start + image.byteLength) };
}

function weld(meshes, distant) {
  const lookup = new Map();
  const vertices = [];
  const indices = [];
  for (const mesh of meshes) {
    for (const i of mesh.indices) {
      const vertex = mesh.vertices[i];
      const key = distant && !mesh.hardEdges ? [...vertex.slice(0, 3).map((v) => v.toFixed(5)), vertex[10], Math.round(vertex[11] * 12)].join(',')
        : [...vertex.slice(0, 6), ...vertex.slice(10)].map((v) => v.toFixed(5)).join(',');
      if (!lookup.has(key)) {
        lookup.set(key, vertices.length);
        vertices.push(vertex);
      }
      indices.push(lookup.get(key));
    }
  }
  return { vertices, indices };
}

function distantCrate(source) {
  const vertices = [];
  const indices = [];
  const low = [0, 1, 2].map((axis) => Math.min(...source.vertices.map((v) => v[axis])));
  const high = [0, 1, 2].map((axis) => Math.max(...source.vertices.map((v) => v[axis])));
  const brown = source.vertices.find((v) => v[10] === 0.59375)?.slice(10);
  if (!brown) throw new Error('Bande de carton introuvable dans l’atlas Kenney');
  for (let axis = 0; axis < 3; axis++) {
    const u = (axis + 1) % 3;
    const v = (axis + 2) % 3;
    for (const sign of [-1, 1]) {
      const base = vertices.length;
      const normal = [0, 0, 0];
      normal[axis] = sign;
      const tangent = [0, 0, 0, 1];
      tangent[u] = 1;
      for (const [a, b] of [[0, 0], [1, 0], [1, 1], [0, 1]]) {
        const point = [0, 0, 0];
        point[axis] = sign < 0 ? low[axis] : high[axis];
        point[u] = a ? high[u] : low[u];
        point[v] = b ? high[v] : low[v];
        vertices.push([...point, ...normal, ...tangent, ...brown]);
      }
      const faces = sign > 0 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2];
      indices.push(...faces.map((i) => i + base));
    }
  }
  return { vertices, indices, hardEdges: true };
}

function glb({ vertices, indices }) {
  const buffer = Buffer.alloc(Math.ceil((48 * vertices.length + 2 * indices.length) / 4) * 4);
  for (const [i, vertex] of vertices.entries()) vertex.forEach((value, j) => buffer.writeFloatLE(value, 48 * i + 4 * j));
  const indexStart = 48 * vertices.length;
  indices.forEach((index, i) => buffer.writeUInt16LE(index, indexStart + 2 * i));
  const accessors = [
    { bufferView: 0, byteOffset: 0, componentType: 5126, count: vertices.length, type: 'VEC3' },
    { bufferView: 0, byteOffset: 12, componentType: 5126, count: vertices.length, type: 'VEC3' },
    { bufferView: 0, byteOffset: 24, componentType: 5126, count: vertices.length, type: 'VEC4' },
    { bufferView: 0, byteOffset: 40, componentType: 5126, count: vertices.length, type: 'VEC2' },
    { bufferView: 1, componentType: 5123, count: indices.length, type: 'SCALAR' },
  ];
  accessors[0].min = [0, 1, 2].map((j) => Math.min(...vertices.map((v) => v[j])));
  accessors[0].max = [0, 1, 2].map((j) => Math.max(...vertices.map((v) => v[j])));
  const doc = {
    asset: { version: '2.0' }, scene: 0, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }], materials,
    meshes: [{ primitives: [{ attributes: { POSITION: 0, NORMAL: 1, TANGENT: 2, TEXCOORD_0: 3 }, indices: 4, material: 0 }] }],
    buffers: [{ byteLength: buffer.length }], accessors,
    bufferViews: [{ buffer: 0, byteLength: indexStart, byteStride: 48 }, { buffer: 0, byteOffset: indexStart, byteLength: 2 * indices.length }],
  };
  const json = Buffer.from(JSON.stringify(doc));
  const size = Math.ceil(json.length / 4) * 4;
  const result = Buffer.alloc(28 + size + buffer.length);
  result.write('glTF'); result.writeUInt32LE(2, 4); result.writeUInt32LE(result.length, 8);
  result.writeUInt32LE(size, 12); result.write('JSON', 16); result.fill(32, 20, 20 + size); json.copy(result, 20);
  result.writeUInt32LE(buffer.length, 20 + size); result.write('BIN\0', 24 + size); buffer.copy(result, 28 + size);
  return result;
}

const meshes = await Promise.all([load(crate, -0.34), load(bucket, 0), load(sign, 0.32)]);
if (meshes.some((mesh) => !mesh.atlas.equals(meshes[0].atlas))) throw new Error('Les sources ne partagent pas le même atlas Kenney');
const near = weld(meshes, false);
const distant = weld([distantCrate(meshes[0]), meshes[1], meshes[2]], true);
await mkdir(output, { recursive: true });
await Promise.all([
  writeFile(join(output, 'near.glb'), glb(near)), writeFile(join(output, 'distant.glb'), glb(distant)),
  writeFile(join(output, 'palette.png'), meshes[0].atlas),
]);
console.log(`Galerie : ${near.indices.length / 3} triangles, ${near.vertices.length} sommets de près, ${distant.vertices.length} sommets à distance.`);
