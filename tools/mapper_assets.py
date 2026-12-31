"""Local mapper assets. No dependencies; game files are read only."""
import json, os, struct, pathlib, sys, subprocess, re, shutil, tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
def ui(french, english):
    return english if os.environ.get('GTA6_MAPPER_LANG') == 'en' else french

ROOT=pathlib.Path(__file__).resolve().parents[1]
CACHE=ROOT/'cache'/'mapper'
CACHE.mkdir(parents=True,exist_ok=True)
def read_glb(file):
    b=pathlib.Path(file).read_bytes()
    magic,version,size=struct.unpack_from('<III',b)
    assert magic==0x46546c67 and version==2 and size==len(b)
    length=struct.unpack_from('<I',b,12)[0]
    return json.loads(b[20:20+length]),memoryview(b)[28+length:]
def write_glb(file,j,bin):
    raw=json.dumps(j,separators=(',',':')).encode()
    raw+=b' '*(-len(raw)%4)
    bin+=b'\0'*(-len(bin)%4)
    pathlib.Path(file).write_bytes(struct.pack('<IIIII',0x46546c67,2,28+len(raw)+len(bin),len(raw),0x4e4f534a)+raw+struct.pack('<II',len(bin),0x004e4942)+bin)
def split_map(source,out=None,cell=1024,origin=None,spatial=True):
    out=pathlib.Path(out or CACHE/'world');out.mkdir(parents=True,exist_ok=True)
    j,bin=read_glb(source);groups={}
    if origin is None:
        maps,nodes=read_world_cache()
        origin=recover_origin(j,nodes)
    for n in j['nodes']:
        if 'mesh' in n:
            for k in range(3):n['matrix'][12+k]+=origin[k]
    if spatial:(CACHE/'spatial.json').write_text(json.dumps(dict(version=1,files=maps),separators=(',',':')))
    for i in j['nodes'][0]['children']:
        n=j['nodes'][i]
        if 'mesh' not in n:continue
        if n.get('children'):raise ValueError('Unexpected nested hierarchy')
        m=n.get('matrix',[1,0,0,0,0,1,0,0,0,0,1,0,*n.get('translation',[0,0,0]),1])
        lo=[float('inf')]*3;hi=[-float('inf')]*3
        for p in j['meshes'][n['mesh']]['primitives']:
            a=j['accessors'][p['attributes']['POSITION']]
            for bits in range(8):
                v=[a['max' if bits&(1<<k) else 'min'][k] for k in range(3)]
                for k in range(3):
                    x=m[12+k]+sum(v[t]*m[t*4+k] for t in range(3))
                    lo[k]=min(lo[k],x);hi[k]=max(hi[k],x)
        key=f'{int((lo[0]+hi[0])//(2*cell))}_{int((lo[1]+hi[1])//(2*cell))}'
        g=groups.setdefault(key,dict(ids=[],min=lo[:],max=hi[:]))
        g['ids'].append(i)
        for k in range(3):g['min'][k]=min(g['min'][k],lo[k]);g['max'][k]=max(g['max'][k],hi[k])
    tiles=[]
    for key,g in groups.items():
        d=dict(asset=dict(version='2.0',generator='Mapper spatial tiles v2'),scene=0,scenes=[dict(nodes=[0])],nodes=[dict(name='world',matrix=j['nodes'][0]['matrix'],children=[])])
        for kind in ['meshes','accessors','bufferViews','materials','textures','images','samplers']:d[kind]=[]
        maps={};chunks=[];offset=0
        def take(kind,idx):
            nonlocal offset
            if idx is None:return None
            mp=maps.setdefault(kind,{})
            if idx in mp:return mp[idx]
            num=len(d[kind]);mp[idx]=num
            a=json.loads(json.dumps(j[kind][idx]));d[kind].append(a)
            if kind=='bufferViews':
                start=a.get('byteOffset',0);data=bytes(bin[start:start+a['byteLength']]);data+=b'\0'*(-len(data)%4)
                a['buffer']=0;a['byteOffset']=offset;offset+=len(data);chunks.append(data)
            elif kind=='accessors':
                if 'sparse' in a:raise ValueError('Sparse accessor unsupported')
                a['bufferView']=take('bufferViews',a['bufferView'])
            elif kind=='images':
                a['bufferView']=take('bufferViews',a['bufferView'])
            elif kind=='textures':
                a['source']=take('images',a['source'])
                if 'sampler' in a:a['sampler']=take('samplers',a['sampler'])
            elif kind=='materials':
                def walk(obj):
                    for k,v in obj.items():
                        if k.endswith('Texture') and isinstance(v,dict) and 'index' in v:v['index']=take('textures',v['index'])
                        elif isinstance(v,dict):walk(v)
                walk(a)
            elif kind=='meshes':
                for p in a['primitives']:
                    for k in p['attributes']:p['attributes'][k]=take('accessors',p['attributes'][k])
                    if 'indices' in p:p['indices']=take('accessors',p['indices'])
                    if 'material' in p:p['material']=take('materials',p['material'])
            return num
        for i in g['ids']:
            n=json.loads(json.dumps(j['nodes'][i]));n['mesh']=take('meshes',n['mesh'])
            d['nodes'][0]['children'].append(len(d['nodes']));d['nodes'].append(n)
        d['buffers']=[dict(byteLength=offset)]
        file=out/(key+'.glb');write_glb(file,d,b''.join(chunks))
        tiles.append(dict(id=key,file=file.name,min=g['min'],max=g['max'],nodes=len(g['ids']),bytes=file.stat().st_size))
    manifest=dict(version=2,source=str(source),sourceBytes=pathlib.Path(source).stat().st_size,cell=cell,origin=origin,coordinateSystem='Game XYZ Z up; origin restored; GLB root converts to Godot.',tiles=tiles)
    (out/'manifest.json').write_text(json.dumps(manifest,indent=2))
    print(f"World: {len(tiles)} tiles, {sum(t['nodes'] for t in tiles)} models, {sum(t['bytes'] for t in tiles)/1048576:.1f} MiB",flush=True)
    return manifest
def index_models():
    models={}
    for p in (ROOT/'mapping_app'/'previews').rglob('*.glb'):
        if p.name=='farmap.glb':continue
        name=re.sub(r'\.(zdr|zft)\.glb$|\.glb$','',p.name)
        models[name]=p.as_posix()
    (CACHE/'models.json').write_text(json.dumps(models,indent=2))
    return models
def drawable_names(folder, models):
    target = folder / 'model-names.txt'
    names = {name.lower() for name in models
             if re.fullmatch(r'[A-Za-z0-9_+.-]+', name) and name not in ('.', '..')}
    # ViceRPF resolves RPF entry names from their hashes. Standalone installations
    # already have the requested names in the Mapper catalogue.
    target.write_text(''.join(f'{name}\n{name}.zdr\n{name}.zft\n' for name in sorted(names)), encoding='ascii')
    return target


def vicerpf(names, *args):
    exe = ROOT / 'tools/vicerpf/vicerpf-v0.3.0-windows-x64/vicerpf.exe'
    if not exe.is_file():
        raise ValueError(ui(f'ViceRPF est absent : {exe}', f'ViceRPF is missing: {exe}'))
    result = subprocess.run([str(exe), '--names', str(names), *map(str, args)], capture_output=True, text=True,
                            encoding='utf-8', errors='replace', timeout=180, creationflags=0x08000000)
    if result.returncode:
        raise ValueError((result.stderr or result.stdout)[-1500:])
    return result.stdout


def export_model(game, entry, destination, names):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='drawable-', dir=destination.parent) as folder:
        vicerpf(names, 'convert', pathlib.Path(game) / entry, '-o', folder)
        models = sorted(pathlib.Path(folder).rglob('*.glb'))
        if not models:
            raise ValueError(ui('La conversion n’a produit aucun GLB.', 'Conversion did not produce a GLB.'))
        expected = pathlib.PureWindowsPath(entry).name.lower() + '.glb'
        model = next((path for path in models if path.name.lower() == expected), models[0])
        temp = pathlib.Path(folder) / 'preview.tmp'
        shutil.copyfile(model, temp)
        temp.replace(destination)
    return destination.as_posix()


def find_drawables(game, pattern, names):
    for line in vicerpf(names, 'find', game, pattern).splitlines():
        entry = line.strip()
        path = pathlib.PureWindowsPath(entry)
        if path.suffix.lower() in ('.zdr', '.zft'):
            yield path.stem.lower(), entry


def drawables_file(game):
    """Where the archive entries found in this installation are kept, so that a model is searched for once."""
    levels = pathlib.Path(game) / 'levels.rpf'
    stat = levels.stat()
    key = jenkins_hash(f'{levels.resolve()}|{stat.st_size}|{stat.st_mtime_ns}'.lower().encode())
    return CACHE / 'catalogue' / f'drawables-{key:08x}.json'


def known_drawables(game):
    try:
        known = json.loads(drawables_file(game).read_text(encoding='utf-8'))
        return known if isinstance(known, dict) else {}
    except (OSError, ValueError):
        return {}


def remember_drawables(game, found):
    target = drawables_file(game)
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_suffix(f'.{os.getpid()}.tmp')
    temporary.write_text(json.dumps({**known_drawables(game), **found}), encoding='utf-8')
    temporary.replace(target)


def prepare_model(name,game):
    if not re.fullmatch(r'[A-Za-z0-9_+.-]+', name) or name in ('.', '..'):
        raise ValueError(ui('Nom de modèle invalide', 'Invalid model name'))
    models = index_models()
    if name in models:
        return models[name]
    if not game or not (pathlib.Path(game) / 'levels.rpf').is_file():
        raise ValueError(ui('Sélectionne le dossier du jeu dans Outils → Paramètres.', 'Set the game folder in Tools → Settings.'))
    with tempfile.TemporaryDirectory(prefix='model-names-', dir=CACHE) as folder:
        names = drawable_names(pathlib.Path(folder), [name])
        entry = known_drawables(game).get(name.lower())
        if entry is None:
            entry = next((entry for model, entry in find_drawables(game, f'*{name}*', names)
                          if model == name.lower()), None)
            if entry is not None:
                remember_drawables(game, {name.lower(): entry})
        if entry is None:
            raise ValueError(ui('Aucun maillage ZDR ou ZFT trouvé dans le jeu pour ce modèle.', 'No ZDR or ZFT mesh was found in the game for this model.'))
        out = ROOT / 'mapping_app/previews/ondemand' / (name + '.glb')
        result = export_model(game, entry, out, names)
    index_models()
    return result


def catalogue_batch(job_dir, number):
    job = json.loads((job_dir / 'job.json').read_text(encoding='utf-8'))
    batch = json.loads((job_dir / f'batch-{number}.json').read_text(encoding='utf-8'))
    cache = job_dir / 'drawables.json'
    stop = job_dir / 'stop'
    results = {}
    # With the detail tool, only what it does not read well is converted: see `converted` in the editor.
    converted = set(job['converted']) if job.get('tool') else job['models'].keys()
    needed = {name.lower() for name, path in job['models'].items() if not path and (name in converted or name in batch)}
    names = drawable_names(job_dir, needed)
    if not cache.exists():
        if needed and (not job['game'] or not (pathlib.Path(job['game']) / 'levels.rpf').is_file()):
            raise ValueError(ui('Sélectionne le dossier du jeu dans Outils → Paramètres.', 'Set the game folder in Tools → Settings.'))
        drawables = {name: entry for name, entry in known_drawables(job['game']).items() if name in needed} if needed else {}
        found = {}
        # Vehicles are all of the second kind: often nothing is left to look for after it.
        for pattern in ('*.zft', '*.zdr'):
            if stop.exists():
                return results
            if needed <= drawables.keys():
                break
            for name, entry in find_drawables(job['game'], pattern, names):
                if name in needed:
                    drawables.setdefault(name, entry)
                    found.setdefault(name, entry)
        if found:
            remember_drawables(job['game'], found)
        cache.write_text(json.dumps(drawables), encoding='utf-8')
    else:
        drawables = json.loads(cache.read_text(encoding='utf-8'))
        for name in {name.lower() for name in batch} - drawables.keys():
            entry = known_drawables(job['game']).get(name)
            if entry is None:
                entry = next((entry for model, entry in find_drawables(job['game'], f'*{name}*', names) if model == name), None)
            if entry is not None:
                drawables[name] = entry
                remember_drawables(job['game'], {name: entry})
    def convert(name):
        if stop.exists():
            return None
        if not re.fullmatch(r'[A-Za-z0-9_+.-]+', name) or name in ('.', '..'):
            return {'error': ui('Nom de modèle invalide', 'Invalid model name')}
        if name.lower() not in drawables:
            return {'error': ui('Aucun maillage ZDR ou ZFT trouvé dans le jeu', 'No ZDR or ZFT mesh was found in the game')}
        try:
            return {'path': export_model(job['game'], drawables[name.lower()], job_dir / 'raw' / (name + '.glb'), names)}
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            return {'error': str(error)}

    # Each conversion is a process of its own that spends its time reading the game.
    with ThreadPoolExecutor(max_workers=max(2, min(6, (os.cpu_count() or 4) // 2))) as pool:
        for name, result in zip(batch, pool.map(convert, batch)):
            if result is not None:
                results[name] = result
    return results

def jenkins_hash(data):
    h = 0
    for byte in data:
        h = (h + byte) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h ^= h >> 6
    h = (h + (h << 3)) & 0xFFFFFFFF
    h ^= h >> 11
    return (h + (h << 15)) & 0xFFFFFFFF


def joaat(name):
    return jenkins_hash(name.lower().encode())


def openrage_cache_file(game, prefix, extension):
    canonical = str(pathlib.Path(game).resolve(strict=True))
    # OpenRAGE hashes the Windows canonical path, including its extended prefix.
    extended = '\\\\?\\'
    if not canonical.startswith(extended):
        canonical = extended + ('UNC\\' + canonical[2:] if canonical.startswith('\\\\') else canonical)
    cache_id = jenkins_hash(canonical.encode('utf-8'))
    return pathlib.Path(os.environ['LOCALAPPDATA']) / 'openrage' / f'{prefix}-{cache_id:08x}.{extension}'


def read_world_cache(game=None):
    if game:
        files = [openrage_cache_file(game, 'gta6-world', 'bin')]
        if not files[0].is_file():
            raise ValueError(ui('Prépare d’abord la carte pour construire l’index spatial de ce jeu.', "Prepare the map first to build this installation's spatial index."))
    else:
        cache = pathlib.Path(os.environ['LOCALAPPDATA']) / 'openrage'
        files = list(cache.glob('gta6-world-*.bin'))
        if len(files) != 1:
            raise ValueError(ui('Indique le dossier du jeu pour sélectionner son cache spatial OpenRAGE.', 'Set the game folder to select its OpenRAGE spatial cache.'))
    b=files[0].read_bytes()
    if b[:8]!=b'ORG6MAP2':raise ValueError(ui('Version du cache spatial inconnue', 'Unknown spatial cache version'))
    at=16
    def u32():
        nonlocal at
        n=struct.unpack_from('<I',b,at)[0];at+=4;return n
    def text():
        nonlocal at
        n=u32();s=b[at:at+n].decode();at+=n;return s
    def floats(n):
        nonlocal at
        v=struct.unpack_from('<'+'f'*n,b,at);at+=4*n;return list(v)
    maps=[]
    for _ in range(u32()):maps.append(dict(path=text(),min=floats(3),max=floats(3)))
    nodes=[]
    for _ in range(u32()):
        key=(u32(),u32());parent=(u32(),u32());level=u32();model=u32()
        reach=floats(1)[0];pos=floats(3);rot=floats(4);scale=floats(2)
        nodes.append(dict(key=key,parent=parent,level=level,model=model,reach=reach,pos=pos,rot=rot,scale=scale))
    return maps,nodes

def recover_origin(j,nodes):
    import statistics
    by_hash={}
    for n in nodes:
        if n['level']==3:by_hash.setdefault(n['model'],[]).append(n['pos'])
    offsets=[]
    for n in j['nodes']:
        if 'mesh' not in n or 'matrix' not in n:continue
        name=re.sub(r'\.(#dr|#ft)$','',n['name'])
        poses=by_hash.get(joaat(name),[])
        if len(poses)!=1:continue
        offsets.append([poses[0][i]-n['matrix'][12+i] for i in range(3)])
    if len(offsets)<10:raise ValueError(ui('Pas assez d’ancres pour retrouver l’origine exacte.', 'Not enough anchors to find the exact origin.'))
    origin=[statistics.median(v[k] for v in offsets) for k in range(3)]
    good=[v for v in offsets if max(abs(v[k]-origin[k]) for k in range(3))<0.02]
    if len(good)<10:raise ValueError(ui('Ancres d’origine incohérentes.', 'Inconsistent origin anchors.'))
    origin=[statistics.median(v[k] for v in good) for k in range(3)]
    print(f'Origin recovered from {len(good)} real placements: {origin}',flush=True)
    return origin



def recover_region_origin(j,xml,approx):
    import xml.etree.ElementTree as ET,statistics
    r=ET.parse(xml).getroot();by={}
    for n in j['nodes']:
        if 'mesh'in n:by.setdefault(re.sub(r'\.(#dr|#ft)$','',n['name']),[]).append(n)
    offsets=[]
    for item in r.findall('./entities/Item'):
        name=item.findtext('archetypeName');p=item.find('position')
        if p is None:continue
        pos=[float(p.attrib[k])for k in ['x','y','z']]
        for n in by.get(name,[]):
            off=[pos[i]-n['matrix'][12+i]for i in range(3)]
            if max(abs(off[k]-approx[k])for k in range(3))<0.7:offsets.append(off)
    if not offsets:raise ValueError(ui('Impossible de recaler la zone détaillée avec un placement réel.', 'Could not align the detailed area with a real placement.'))
    origin=[statistics.median(v[k]for v in offsets)for k in range(3)]
    if max(max(abs(v[k]-origin[k])for k in range(3))for v in offsets)>0.02:raise ValueError(ui('Origines détaillées incohérentes.', 'Inconsistent detail origins.'))
    print('HD origin',origin,'anchors',len(offsets),flush=True)
    return origin

def prepare_region(game,x,y,job=None,existing=None):
    import hashlib
    if not game or not (pathlib.Path(game) / 'levels.rpf').is_file():
        raise ValueError(ui('Sélectionne le dossier du jeu dans Outils → Paramètres.', 'Set the game folder in Tools → Settings.'))
    maps, _ = read_world_cache(game)
    candidates = [tile for tile in maps if 'occl' not in tile['path'].lower()]
    if not candidates:
        raise ValueError(ui('L’index du jeu ne contient aucune zone détaillable.', 'The game index does not contain any suitable detail areas.'))
    def score(t):
        dist=sum(max(t['min'][k]-v,0,v-t['max'][k])**2 for k,v in enumerate([x,y]))
        middle=sum(((t['min'][k]+t['max'][k])/2-v)**2 for k,v in enumerate([x,y]))
        area=max(t['max'][0]-t['min'][0],1)*max(t['max'][1]-t['min'][1],1)
        # Prefer coverage at the target, then the most local map within that coverage.
        return (dist, area, middle)
    chosen=min(candidates,key=score)
    ident=hashlib.sha256(chosen['path'].encode()).hexdigest()[:12]
    out=CACHE/'regions'/ident;out.mkdir(parents=True,exist_ok=True)
    if (out/'native/manifest.json').exists():return dict(ok=True,id=ident,path=out.as_posix(),cached=True)
    exe=ROOT/'tools/openrage/openrage-v0.8.0-windows-x86_64/openrage.exe'
    source=out/'source.glb';xml=out/'source.xml'
    def run(args):
        r=subprocess.run([str(exe),*map(str,args)],capture_output=True,encoding='utf-8',errors='replace',timeout=900,creationflags=0x08000000)
        if r.returncode:raise ValueError((r.stderr+r.stdout)[-2000:])
        return r.stdout+'\n'+r.stderr
    if existing:
        source=pathlib.Path(existing[0]);xml=pathlib.Path(existing[1]);log=pathlib.Path(existing[2]).read_text(encoding='utf-8-sig')
    else:
        run(['xml','--game',game,chosen['path'],'-o',xml])
        log=run(['map','--game',game,chosen['path'],'-o',source])
        (out/'export.log').write_text(log,encoding='utf-8')
    match=re.search(r'around \(([-\d.]+), ([-\d.]+), ([-\d.]+)\)',log)
    if not match:raise ValueError(ui('Origine absente du journal openRAGE', 'Origin not found in the OpenRAGE log'))
    j,unused=read_glb(source)
    origin=recover_region_origin(j,xml,[float(v)for v in match.groups()])
    del j,unused
    manifest=bake_native(source,out/'native',origin,64)
    descriptor=dict(id=ident,center=[x,y],path=out.as_posix(),source=chosen['path'],tile_count=len(manifest['tiles']))
    regions_file=CACHE/'regions.json'
    regions=json.loads(regions_file.read_text())if regions_file.exists()else[]
    regions=[r for r in regions if r['id']!=ident]+[descriptor]
    tmp=regions_file.with_suffix('.tmp');tmp.write_text(json.dumps(regions));tmp.replace(regions_file)
    if not existing and source.resolve().parent==out.resolve():source.unlink(missing_ok=True)
    return dict(ok=True,id=ident,path=out.as_posix(),tiles=len(manifest['tiles']))



def bake_native(source, out, origin, cell):
    project = ROOT / 'gta6mapper'
    editor = ROOT / 'tools/godot/Godot_v4.3-stable_win64_console.exe'
    release = ROOT / 'build/GTA6Mapper.exe'
    embedded = os.environ.get('GTA6_MAPPER_ENGINE', '')
    if embedded and pathlib.Path(embedded).is_absolute() and pathlib.Path(embedded).is_file():
        launch = [embedded]
    elif (project / 'project.godot').is_file() and editor.is_file():
        launch = [str(editor), '--path', str(project)]
    elif release.is_file() and release.with_suffix('.pck').is_file():
        launch = [str(release), '--main-pack', str(release.with_suffix('.pck'))]
    else:
        raise ValueError(ui('Moteur de préparation introuvable. Vérifie les fichiers GTA6Mapper.exe et GTA6Mapper.pck dans build/.', 'Map preparation engine not found. Check GTA6Mapper.exe and GTA6Mapper.pck in build/.'))

    # These workers only read geometry and write resources; they need no GPU or window.
    launch += ['--headless']
    out = pathlib.Path(out)
    out.mkdir(parents=True, exist_ok=True)
    for script, log_name, script_args in (
        ('bake_world.gd', 'bake.log', [str(source), str(out), *map(str, origin), str(cell)]),
        ('bake_collisions.gd', 'collisions.log', [out.as_posix()]),
    ):
        log = out / log_name
        result = subprocess.run(
            [*launch, '--log-file', str(log), '--script', f'res://scripts/{script}', '--', *script_args],
            capture_output=True, encoding='utf-8', errors='replace', timeout=900, creationflags=0x08000000,
        )
        manifest = out / 'manifest.json'
        if result.returncode or not manifest.is_file():
            raise ValueError(ui(f'La préparation de la carte a échoué. Consulte {log}.', f'Map preparation failed. See {log}.'))
    return json.loads(manifest.read_text(encoding='utf-8'))

@contextmanager
def openrage_preparation_lock():
    # Several Mapper installations can share one OpenRAGE index.
    import ctypes
    from ctypes import wintypes
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateMutexW.argtypes = [ctypes.c_void_p, wintypes.BOOL, wintypes.LPCWSTR]
    kernel.CreateMutexW.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.ReleaseMutex.argtypes = [wintypes.HANDLE]
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = kernel.CreateMutexW(None, False, r'Local\GTA6Mapper.OpenRAGE.Preparation')
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    acquired = False
    try:
        state = kernel.WaitForSingleObject(handle, 3_600_000)
        acquired = state in (0, 0x80)
        if state == 0x102:
            raise ValueError(ui('Une autre préparation OpenRAGE est encore en cours.', 'Another OpenRAGE preparation is still running.'))
        if not acquired:
            raise ctypes.WinError(ctypes.get_last_error())
        yield
    finally:
        if acquired:
            kernel.ReleaseMutex(handle)
        kernel.CloseHandle(handle)


def prepare_world(game=None, log=None):
    source = ROOT / 'mapping_app/previews/farmap.glb'
    game_dir = pathlib.Path(game) if game else None
    if game_dir and not (game_dir / 'levels.rpf').is_file():
        raise ValueError(ui('Sélectionne le dossier du jeu qui contient levels.rpf dans Outils → Paramètres.', 'Set the game folder containing levels.rpf in Tools → Settings.'))
    missing_index = game_dir and any(not openrage_cache_file(game_dir, prefix, extension).is_file()
                                     for prefix, extension in [('index', 'sqlite'), ('gta6-world', 'bin')])
    if not source.is_file() or missing_index:
        if not game_dir:
            raise ValueError(ui('Sélectionne le dossier du jeu qui contient levels.rpf dans Outils → Paramètres.', 'Set the game folder containing levels.rpf in Tools → Settings.'))
        openrage = ROOT / 'tools/openrage/openrage-v0.8.0-windows-x86_64/openrage.exe'
        if not openrage.is_file():
            raise ValueError(ui(f'Installe OpenRAGE 0.8.0 à cet emplacement : {openrage}', f'Install OpenRAGE 0.8.0 at this path: {openrage}'))
        source.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix='farmap-', dir=source.parent) as folder:
            temporary_map = pathlib.Path(folder) / source.name
            log = log or CACHE / 'openrage-world.log'
            with log.open('wb') as output:
                for arguments in (['index'], ['map', '-o', str(temporary_map)]):
                    result = subprocess.run(
                        [str(openrage), *arguments, '--game', str(game_dir)],
                        stdout=output, stderr=subprocess.STDOUT, timeout=3600, creationflags=0x08000000,
                    )
                    if result.returncode:
                        with log.open('rb') as errors:
                            errors.seek(max(log.stat().st_size - 4096, 0))
                            locked = b'database is locked' in errors.read().lower()
                        if locked:
                            raise ValueError(ui('L’index OpenRAGE est utilisé par une autre préparation. Attends sa fin avant de relancer.', 'Another preparation is using the OpenRAGE index. Wait for it to finish.'))
                        raise ValueError(ui(f'Échec de la commande OpenRAGE {arguments[0]}. Consulte {log}.', f'OpenRAGE {arguments[0]} failed. See {log}.'))
            if not temporary_map.is_file():
                raise ValueError(ui(f'OpenRAGE n’a pas généré le fond de carte. Consulte {log}.', f'OpenRAGE did not generate the base map. See {log}.'))
            temporary_map.replace(source)
    j,unused=read_glb(source);maps,nodes=read_world_cache(game);origin=recover_origin(j,nodes)
    del j,unused,nodes
    (CACHE/'spatial.json').write_text(json.dumps(dict(version=1,files=maps),separators=(',',':')))
    (CACHE/'source_origin.json').write_text(json.dumps(dict(origin=origin,sourceBytes=source.stat().st_size)))
    bake_native(source,CACHE/'world/native',origin,512);index_models()

if __name__=='__main__':
    cmd=sys.argv[1]
    if cmd=='world':
        game = sys.argv[2] if len(sys.argv) > 2 else None
        result_path = pathlib.Path(sys.argv[3]) if len(sys.argv) > 3 else None
        try:
            with openrage_preparation_lock():
                prepare_world(game, result_path.with_suffix('.openrage.log') if result_path else None)
            result = {'ok': True}
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            result = {'ok': False, 'error': str(error)}
        if result_path:
            temporary_result = result_path.with_suffix('.tmp')
            temporary_result.write_text(json.dumps(result), encoding='utf-8')
            temporary_result.replace(result_path)
        if not result['ok']:
            sys.exit(result['error'])
    elif cmd=='region':
        game,x,y,job=sys.argv[2:6]
        try:result=prepare_region(game,float(x),float(y),job)
        except Exception as e:result=dict(ok=False,error=str(e))
        dest=pathlib.Path(job);tmp=dest.with_suffix('.tmp');tmp.write_text(json.dumps(result),encoding='utf-8');tmp.replace(dest)
    elif cmd=='index':print('Local models:',len(index_models()))
    elif cmd == 'catalogue-batch':
        job_dir, number = pathlib.Path(sys.argv[2]), int(sys.argv[3])
        try:
            result = catalogue_batch(job_dir, number)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            (job_dir / 'conversion.log').write_text(str(error), encoding='utf-8')
            sys.exit(1)
        target = job_dir / f'batch-{number}-result.json'
        target.with_suffix('.tmp').write_text(json.dumps(result), encoding='utf-8')
        target.with_suffix('.tmp').replace(target)
    elif cmd=='model':
        name,game,job=sys.argv[2:5]
        try:result=dict(ok=True,model=name,path=prepare_model(name,game))
        except Exception as e:result=dict(ok=False,model=name,error=str(e))
        dest=pathlib.Path(job);tmp=dest.with_suffix('.tmp');tmp.write_text(json.dumps(result,ensure_ascii=False),encoding='utf-8');tmp.replace(dest)
