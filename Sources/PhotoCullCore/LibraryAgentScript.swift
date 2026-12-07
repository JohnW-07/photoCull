/// The library helper run on the PC. Sent over stdin at every start, so nothing is installed there.
/// Protocol: a JSON request line (`write` is followed by `len` bytes); reply = a JSON line {ok, len, error?} and `len`
/// bytes. A failed request is reported and the loop goes on. Images need Pillow; without it `tile`/`preview` fail and
/// the Mac decodes the file itself.
enum LibraryAgentScript {
    static let source = #"""
import io, json, os, sys

try:                                   # at start, while the library opens, not on the first image (~0.3 s)
    from PIL import Image, ImageOps
except ImportError:
    Image = None

inp, out = sys.stdin.buffer, sys.stdout.buffer
PHOTOS = ('.jpg', '.jpeg', '.heic', '.heif', '.hif')
EDIT = '-photoCullEdit'
SLACK = 1.25


def send(body=b'', **head):
    head.setdefault('ok', True)
    head['len'] = len(body)
    out.write(json.dumps(head).encode() + b'\n')
    out.write(body)
    out.flush()


def scan(root):
    """Folders that directly hold photos: [{d: path relative to root ('' = root), n: names, s: sizes}]."""
    if not os.path.isdir(root):
        raise FileNotFoundError('not found: ' + root)
    folders, stack = [], ['']
    while stack:
        rel = stack.pop()
        names, sizes = [], []
        with os.scandir(os.path.join(root, rel) if rel else root) as entries:
            for entry in entries:
                if entry.name.startswith('.'):
                    continue
                if entry.is_dir(follow_symlinks=False):
                    if not entry.name.endswith(EDIT):
                        stack.append(rel + '/' + entry.name if rel else entry.name)
                elif os.path.splitext(entry.name)[1].lower() in PHOTOS:
                    names.append(entry.name)
                    sizes.append(entry.stat().st_size)
        if names:
            folders.append({'d': rel, 'n': names, 's': sizes})
    return json.dumps(folders).encode()


def image(path, px, quality):
    """An upright JPEG about px on its long side, decoded at reduced scale (JPEG DCT scaling); the color profile
    is kept. Within SLACK of px it is sent as decoded: resampling ~6 MP costs more than the Mac's decoder does."""
    if Image is None:
        raise RuntimeError('Pillow is not installed on this computer')
    with Image.open(path) as source:
        icc = source.info.get('icc_profile')
        width, height = source.size
        scale = min(1.0, px / max(width, height))
        source.draft('RGB', (max(1, round(width * scale)), max(1, round(height * scale))))   # the real target box
        picture = ImageOps.exif_transpose(source)
        if picture.mode != 'RGB':
            picture = picture.convert('RGB')
        if max(picture.size) > px * SLACK:
            picture.thumbnail((px, px))
        buffer = io.BytesIO()
        picture.save(buffer, 'JPEG', quality=quality, **({'icc_profile': icc} if icc else {}))
        return buffer.getvalue()


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    part = path + '.part'
    with open(part, 'wb') as file:
        file.write(data)
    os.replace(part, path)


def handle(request, payload):
    op = request['op']
    if op == 'ping':
        return send()
    if op == 'scan':
        return send(scan(request['root']))
    if op in ('tile', 'preview'):
        return send(image(request['path'], request['px'], 85 if op == 'tile' else 90))
    if op == 'read':
        with open(request['path'], 'rb') as file:
            return send(file.read())
    if op == 'write':
        write(request['path'], payload)
        return send()
    if op == 'exists':
        return send(json.dumps([p for p in request['paths'] if os.path.exists(p)]).encode())
    raise ValueError('unknown op ' + op)


while True:
    line = inp.readline()
    if not line:
        break
    request = json.loads(line)
    payload = inp.read(request['len']) if request.get('op') == 'write' else b''
    try:
        handle(request, payload)
    except Exception as error:
        send(ok=False, error='%s: %s' % (type(error).__name__, error))
"""#
}
