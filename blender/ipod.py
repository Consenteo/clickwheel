"""Models an iPod classic and renders the layers the Mac app composites.

  blender -b -P blender/ipod.py -- --finish black --out renders [--draft] [--only body,press-menu]

script/render.sh runs this for every finish and packs the results for the app.

Units: 1 Blender unit = 10 mm. The front face looks down -Y; the camera is far
away with a long lens, so the screen stays an exact rectangle in the render.
"""
import bpy, bmesh, math, sys, os, json
from mathutils import Vector
from bpy_extras.object_utils import world_to_camera_view

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default
FINISH = arg("--finish", "black")
OUT = os.path.abspath(arg("--out", "Resources"))
DRAFT = "--draft" in argv
ONLY = arg("--only")
os.makedirs(OUT, exist_ok=True)

# --- real dimensions, cm -------------------------------------------------
W, H, D = 6.18, 10.35, 1.05
CORNER = 0.62
GLASS_W, GLASS_H, GLASS_R = 5.50, 4.28, 0.16      # black window around the LCD
LCD_W, LCD_H = 5.08, 3.81                          # 2.5 inch, 4:3
GLASS_Z = H / 2 - 0.34 - GLASS_H / 2
WHEEL_R, BTN_R = 1.93, 0.69
WHEEL_Z = -H / 2 + 0.72 + WHEEL_R
FRONT = -D / 2

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
col = scene.collection

def srgb(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return [x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4 for x in c] + [1]

# --- geometry helpers ----------------------------------------------------
def rrect(w, h, r, n=24, power=2.0):
    """Rounded rectangle outline (x, z). power > 2 squares the corner off a little."""
    pts = []
    for cx, cz, a0 in ((w/2-r, h/2-r, 0), (-w/2+r, h/2-r, 90), (-w/2+r, -h/2+r, 180), (w/2-r, -h/2+r, 270)):
        for i in range(n + 1):
            a = math.radians(a0 + 90 * i / n)
            c, s = math.cos(a), math.sin(a)
            pts.append((cx + r * math.copysign(abs(c) ** (2/power), c), cz + r * math.copysign(abs(s) ** (2/power), s)))
    return pts

def circle(r, n=256):
    return [(r * math.cos(2*math.pi*i/n), r * math.sin(2*math.pi*i/n)) for i in range(n)]

def loft(name, rings, mat, cap_front=True, cap_back=True, center=(0, 0)):
    """rings: list of (outline, y) with equal point counts, front to back."""
    bm = bmesh.new()
    loops = [[bm.verts.new((x, y, z)) for x, z in pts] for pts, y in rings]
    n = len(loops[0])
    for a, b in zip(loops, loops[1:]):
        for i in range(n):
            j = (i + 1) % n
            if (a[i].co - a[j].co).length < 1e-7 and (b[i].co - b[j].co).length < 1e-7: continue
            bm.faces.new((a[i], b[i], b[j], a[j]))
    if cap_front: bm.faces.new(loops[0])
    if cap_back: bm.faces.new(list(reversed(loops[-1])))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    me.materials.append(mat)
    if name == "Face": me.materials.append(cut_mat)
    ob = bpy.data.objects.new(name, me); col.objects.link(ob)
    ob.location = (center[0], 0, center[1])
    for p in me.polygons: p.use_smooth = True
    me.set_sharp_from_angle(angle=math.radians(35))
    return ob

# --- materials -----------------------------------------------------------
def material(name, color, rough, metallic=0.0, coat=0.0, coat_rough=0.03, spec=0.5):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = color
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Coat Weight"].default_value = coat
    b.inputs["Coat Roughness"].default_value = coat_rough
    b.inputs["Specular IOR Level"].default_value = spec
    return m

def add_grain(m, scale, bump_strength, speckle, rough_var=0.0):
    """Bead-blasted metal and moulded plastic: a bump you can just make out, plus a
    speckle in the colour, which also keeps the denoiser from wiping it away."""
    nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    tc = nt.nodes.new("ShaderNodeTexCoord")
    n = nt.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = scale; n.inputs["Detail"].default_value = 2
    nt.links.new(tc.outputs["Object"], n.inputs["Vector"])
    bump = nt.nodes.new("ShaderNodeBump"); bump.inputs["Strength"].default_value = bump_strength; bump.inputs["Distance"].default_value = 0.004
    nt.links.new(n.outputs["Fac"], bump.inputs["Height"]); nt.links.new(bump.outputs["Normal"], b.inputs["Normal"])
    def vary(socket, lo, hi):
        mr = nt.nodes.new("ShaderNodeMapRange"); mr.inputs["From Min"].default_value = 0.3; mr.inputs["From Max"].default_value = 0.7
        mr.inputs["To Min"].default_value = lo; mr.inputs["To Max"].default_value = hi
        nt.links.new(n.outputs["Fac"], mr.inputs["Value"]); nt.links.new(mr.outputs["Result"], socket)
    c = b.inputs["Base Color"].default_value[:]
    mul = nt.nodes.new("ShaderNodeVectorMath"); mul.operation = "SCALE"; mul.inputs[0].default_value = c[:3]
    vary(mul.inputs["Scale"], 1 - speckle, 1 + speckle); nt.links.new(mul.outputs[0], b.inputs["Base Color"])
    if rough_var:
        r = b.inputs["Roughness"].default_value
        vary(b.inputs["Roughness"], r - rough_var, r + rough_var)

# finish: body, body roughness, polished edge, wheel, button, lettering
FINISHES = {
    "black":  ("626266", 0.36, "9a9aa0", "0c0c0d", "626266", "e9e9ec"),
    "silver": ("d9dadd", 0.38, "f4f4f6", "f1f1f2", "d2d3d7", "85888e"),
    "red":    ("d6474c", 0.36, "ffa3a3", "0c0c0d", "d6474c", "e9e9ec"),
    "blue":   ("6fa3d8", 0.36, "cfe6ff", "f1f1f2", "6fa3d8", "7b8794"),
    "gold":   ("ecd3a6", 0.37, "fff1d6", "f1f1f2", "ecd3a6", "94836a"),
    "green":  ("a3cfa4", 0.37, "defadf", "f1f1f2", "a3cfa4", "788a7b"),
}
body_hex, body_rough, cut_hex, wheel_hex, button_hex, legend_hex = FINISHES[FINISH]
DARK_WHEEL = wheel_hex == "0c0c0d"
alu = material("Face", srgb(body_hex), body_rough, 1.0)
cut_mat = material("Diamond cut", srgb(cut_hex), 0.15, 1.0)
wheel_mat = material("Wheel", srgb(wheel_hex), 0.41, spec=0.42)
button_mat = material("Button", srgb(button_hex), 0.31, 1.0)
legend_mat = material("Legend", srgb(legend_hex), 0.6)
add_grain(alu, 125, 0.30, 0.10, 0.07)
add_grain(button_mat, 125, 0.24, 0.08, 0.06)
add_grain(wheel_mat, 150, 0.22, 0.10 if DARK_WHEEL else 0.02, 0.05)
steel = material("Steel", srgb("e2e3e5"), 0.06, 1.0)
gap_mat = material("Gap", srgb("050505"), 0.7)
glass_mat = material("Glass", srgb("020203"), 0.5, coat=0.42, coat_rough=0.05, spec=0.0)

def bow_normals(m, kx, kz):
    """Fans the shading normals out from the centre, so a flat pane reflects a
    soft falloff across its surface instead of one even tone."""
    nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    tc = nt.nodes.new("ShaderNodeTexCoord"); geo = nt.nodes.new("ShaderNodeNewGeometry")
    mul = nt.nodes.new("ShaderNodeVectorMath"); mul.operation = "MULTIPLY"; mul.inputs[1].default_value = (kx, 0, kz)
    add = nt.nodes.new("ShaderNodeVectorMath"); add.operation = "ADD"
    nor = nt.nodes.new("ShaderNodeVectorMath"); nor.operation = "NORMALIZE"
    nt.links.new(tc.outputs["Object"], mul.inputs[0]); nt.links.new(mul.outputs[0], add.inputs[0])
    nt.links.new(geo.outputs["Normal"], add.inputs[1]); nt.links.new(add.outputs[0], nor.inputs[0])
    nt.links.new(nor.outputs[0], b.inputs["Coat Normal"])
bow_normals(glass_mat, -0.02, 0.012)

# --- body ----------------------------------------------------------------
def rounded(w, h, r, inset):
    return rrect(w - 2*inset, h - 2*inset, max(r - inset, 0.02))

# Front shell: flat face that rolls over at the edge, meets the steel back.
E = 0.20
rings = [(rounded(W, H, CORNER, E * (1 - math.sin(math.radians(a)))), FRONT + E * (1 - math.cos(math.radians(a)))) for a in range(0, 91, 6)]
rings.insert(0, (rounded(W, H, CORNER, E + 0.03), FRONT))
rings.append((rounded(W, H, CORNER, 0), FRONT + 0.40))
face = loft("Face", rings, alu, cap_back=False)

# Polished steel back, sits a hair proud of the front shell.
rings = [(rounded(W, H, CORNER, 0.03), FRONT + 0.40), (rounded(W, H, CORNER, -0.004), FRONT + 0.415)]
R = 0.42
for a in range(0, 91, 6):
    rings.append((rounded(W, H, CORNER, R * (1 - math.cos(math.radians(a)))), D/2 - R + R * math.sin(math.radians(a))))
back = loft("Back", rings, steel)

def cut(target, outline, depth, center, bevel=0.012):
    c = loft("Cut", [(outline, FRONT - 0.2), (outline, FRONT + depth)], gap_mat, center=center)
    mod = target.modifiers.new("Cut", "BOOLEAN"); mod.object = c; mod.operation = "DIFFERENCE"; mod.solver = "EXACT"
    c.hide_render = True; c.hide_viewport = True
    return c
cut(face, rrect(GLASS_W, GLASS_H, GLASS_R), 0.30, (0, GLASS_Z))
cut(face, circle(WHEEL_R + 0.018), 0.30, (0, WHEEL_Z))
bev = face.modifiers.new("Edge", "BEVEL"); bev.width = 0.026; bev.segments = 2; bev.profile = 0.5; bev.material = 1; bev.limit_method = "ANGLE"; bev.angle_limit = math.radians(50)
wn = face.modifiers.new("Normals", "WEIGHTED_NORMAL"); wn.keep_sharp = True; wn.weight = 100
loft("Floor", [(rounded(W, H, CORNER, 0.25), FRONT + 0.28), (rounded(W, H, CORNER, 0.25), FRONT + 0.30)], gap_mat)

# --- screen --------------------------------------------------------------
g = 0.012
glass_rings = [(rrect(GLASS_W-2*g-0.04, GLASS_H-2*g-0.04, GLASS_R-0.02), FRONT), (rrect(GLASS_W-2*g-0.03, GLASS_H-2*g-0.03, GLASS_R-0.015), FRONT),
               (rrect(GLASS_W-2*g-0.010, GLASS_H-2*g-0.010, GLASS_R-0.005), FRONT + 0.005), (rrect(GLASS_W-2*g, GLASS_H-2*g, GLASS_R), FRONT + 0.018), (rrect(GLASS_W-2*g, GLASS_H-2*g, GLASS_R), FRONT + 0.2)]
loft("Glass", glass_rings, glass_mat, center=(0, GLASS_Z))

# --- click wheel ---------------------------------------------------------
pivot = bpy.data.objects.new("WheelPivot", None); col.objects.link(pivot)
pivot.location = (0, FRONT, WHEEL_Z)
def ring_profile(ro, ri, mat, name):
    b = 0.022
    rings = [(circle(ro), 0.2), (circle(ro), b), (circle(ro - b*0.3), b*0.3), (circle(ro - b), 0.0), *[(circle(ro - b - 0.02 - (ro - ri - 2*b - 0.04) * i / 16), 0.045 * math.sin(math.pi * i / 16) ** 1.2) for i in range(17)], (circle(ri + b), 0.0), (circle(ri + b*0.3), b*0.3), (circle(ri), b), (circle(ri), 0.2)]
    return loft(name, rings, mat, cap_front=False, cap_back=False)
wheel = ring_profile(WHEEL_R, BTN_R + 0.014, wheel_mat, "Wheel"); wheel.parent = pivot
# The centre button is very slightly dished.
btn_rings = []
for i in range(1, 25):
    r = (BTN_R - 0.02) * i / 24
    btn_rings.append((circle(r), 0.052 * (1 - (i / 24) ** 2)))
btn_rings += [(circle(BTN_R - 0.006), 0.006), (circle(BTN_R), 0.02), (circle(BTN_R), 0.2)]
button = loft("Button", btn_rings, button_mat, cap_back=False)
button.location = (0, FRONT, WHEEL_Z)

# --- legends, printed on the wheel --------------------------------------
LEG = (WHEEL_R + BTN_R) / 2 + 0.24
def dish(x, z):
    """Just above the dished ring at this spot."""
    b = 0.022; t = (WHEEL_R - b - 0.02 - math.hypot(x, z)) / (WHEEL_R - BTN_R - 0.014 - 2*b - 0.04)
    return 0.045 * math.sin(math.pi * min(max(t, 0), 1)) ** 1.2 - 0.004
def flat(name, polys, x, z):
    bm = bmesh.new()
    for poly in polys:
        f = bm.faces.new([bm.verts.new((px + x, dish(px + x, pz + z), pz + z)) for px, pz in poly])
        f.normal_update()
        if f.normal.y > 0: f.normal_flip()
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free(); me.materials.append(legend_mat)
    ob = bpy.data.objects.new(name, me); col.objects.link(ob); ob.parent = pivot; ob.visible_shadow = False      # printed on, not floating
def tri(x, d, h, w): return [(x, h/2), (x + d*w, 0), (x, -h/2)]
def bar(x, h, w): return [(x - w/2, h/2), (x + w/2, h/2), (x + w/2, -h/2), (x - w/2, -h/2)]
ih, iw = 0.20, 0.165
flat("Next", [tri(-0.20, 1, ih, iw), tri(-0.035, 1, ih, iw), bar(0.158, ih, 0.036)], LEG, 0)
flat("Prev", [tri(0.20, -1, ih, iw), tri(0.035, -1, ih, iw), bar(-0.158, ih, 0.036)], -LEG, 0)
flat("Play", [tri(-0.20, 1, ih, 0.19), bar(0.075, ih, 0.05), bar(0.165, ih, 0.05)], 0, -LEG)
cu = bpy.data.curves.new("Menu", "FONT"); cu.body = "MENU"; cu.align_x = "CENTER"; cu.align_y = "CENTER"
cu.font = bpy.data.fonts.load("/System/Library/Fonts/Supplemental/Arial Bold.ttf"); cu.size = 0.315; cu.space_character = 1.03
cu.materials.append(legend_mat)
menu = bpy.data.objects.new("Menu", cu); col.objects.link(menu); menu.parent = pivot; menu.visible_shadow = False
menu.rotation_euler = (math.pi/2, 0, 0); menu.location = (0, dish(0, LEG + 0.1) - 0.004, LEG + 0.01)

# --- light: a soft studio sweep -----------------------------------------
def area(name, loc, size, power, target=(0, 0, 0), color=(1, 1, 1)):
    l = bpy.data.lights.new(name, "AREA"); l.shape = "RECTANGLE"; l.size, l.size_y = size; l.energy = power; l.color = color
    o = bpy.data.objects.new(name, l); col.objects.link(o); o.location = loc
    o.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    return o
world = bpy.data.worlds.new("W"); scene.world = world; world.use_nodes = True
nt = world.node_tree; bg = nt.nodes["Background"]
# Gradient surroundings give the metal something to reflect.
tc = nt.nodes.new("ShaderNodeTexCoord"); sep = nt.nodes.new("ShaderNodeSeparateXYZ"); ramp = nt.nodes.new("ShaderNodeValToRGB")
nt.links.new(tc.outputs["Generated"], sep.inputs[0])
mr = nt.nodes.new("ShaderNodeMapRange"); mr.inputs["From Min"].default_value = -1
nt.links.new(sep.outputs["Z"], mr.inputs["Value"]); nt.links.new(mr.outputs["Result"], ramp.inputs[0]); nt.links.new(ramp.outputs[0], bg.inputs[0])
cr = ramp.color_ramp; cr.interpolation = "EASE"
cr.elements[0].position, cr.elements[0].color = 0.30, (0.05, 0.05, 0.055, 1)
cr.elements[1].position, cr.elements[1].color = 0.78, (0.72, 0.74, 0.78, 1)
bg.inputs[1].default_value = 0.8
base_lights = [
    area("Key", (-9, -34, 30), (34, 20), 15000, (0, 0, 2)),       # falls off down the face
    area("Rim left", (-30, -5, 4), (6, 40), 5200),                 # the three edge lines
    area("Rim right", (30, -4, -2), (5, 34), 3000, color=(0.93, 0.96, 1)),
    area("Top", (0, -3, 30), (30, 5), 6500),
]
# The moving light: one tall soft strip, rendered alone at five places. The app
# fades between them as the iPod is carried around the desktop.
GLINTS = 5
strip = area("Strip", (0, -8.5, 5), (1.3, 30), 210 if FINISH == "black" else 120, (0, 0, 5))
strip.rotation_euler = (math.radians(90), 0, 0); strip.hide_render = True

# --- camera --------------------------------------------------------------
cam = bpy.data.cameras.new("Cam"); co = bpy.data.objects.new("Cam", cam); col.objects.link(co); scene.camera = co
co.location = (0, -120, 0); co.rotation_euler = (math.pi/2, 0, 0)
MARGIN = 0.06
cam.sensor_fit = "VERTICAL"; cam.sensor_height = 24
cam.lens = 24 * (120 + FRONT + 0.4) / (H + 2*MARGIN); cam.clip_end = 500
PX = 220                                             # pixels per cm
rx, ry = round((W + 2*MARGIN) * PX), round((H + 2*MARGIN) * PX)
rx += rx % 2; ry += ry % 2
r = scene.render
r.resolution_x, r.resolution_y, r.resolution_percentage = rx, ry, (40 if DRAFT else 100)
r.film_transparent = True
r.image_settings.file_format = "PNG"; r.image_settings.color_mode = "RGBA"; r.image_settings.color_depth = "8"
scene.view_settings.view_transform = "AgX"
scene.view_settings.look = "AgX - Medium High Contrast"
scene.view_settings.exposure = 0.0
r.engine = "CYCLES"
c = scene.cycles; c.samples = 48 if DRAFT else 192; c.use_denoising = True; c.seed = 7; c.use_animated_seed = False
prefs = bpy.context.preferences.addons["cycles"].preferences
prefs.compute_device_type = "METAL"; prefs.get_devices()
for d in prefs.devices: d.use = d.type == "METAL"
c.device = "GPU"

bpy.context.view_layer.update()
def px(x, z, y=FRONT):
    v = world_to_camera_view(scene, co, Vector((x, y, z)))
    return v.x, 1 - v.y
def rect(cx, cz, w, h):
    x0, y0 = px(cx - w/2, cz + h/2); x1, y1 = px(cx + w/2, cz - h/2)
    return [round(v, 6) for v in (x0, y0, x1 - x0, y1 - y0)]
wr = rect(0, WHEEL_Z, 2*(WHEEL_R + 0.10), 2*(WHEEL_R + 0.10))
with open(os.path.join(OUT, "layout.json"), "w") as f:
    json.dump({"pixels": [rx, ry], "millimetres": [(W + 2*MARGIN)*10, (H + 2*MARGIN)*10],
               "lcd": rect(0, GLASS_Z, LCD_W, LCD_H), "glass": rect(0, GLASS_Z, GLASS_W, GLASS_H),
               "wheel": rect(0, WHEEL_Z, 2*WHEEL_R, 2*WHEEL_R), "button": rect(0, WHEEL_Z, 2*BTN_R, 2*BTN_R),
               "wheelCrop": wr}, f, indent=1)

if "--save" in argv:
    bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(arg("--save")))      # hero.py builds on this

# --- passes --------------------------------------------------------------
TILT = math.radians(3.2)
def pose(rx_=0, rz_=0, sink=0, btn=0):
    pivot.rotation_euler = (rx_, 0, rz_); pivot.location.y = FRONT + sink; button.location.y = FRONT + btn
def wanted(name): return not ONLY or name in ONLY.split(",")

passes = {"body": (), "press-menu": (-TILT, 0, .02), "press-play": (TILT, 0, .02),
          "press-next": (0, -TILT, .02), "press-prev": (0, TILT, .02), "press-select": (0, 0, 0, .085)}
for name, p in passes.items():
    if not wanted(name): continue
    pose(*p)
    crop = name != "body"
    r.use_border = r.use_crop_to_border = crop
    if crop:
        r.border_min_x, r.border_max_x = wr[0], wr[0] + wr[2]
        r.border_min_y, r.border_max_y = 1 - wr[1] - wr[3], 1 - wr[1]
    r.filepath = os.path.join(OUT, f"{FINISH}-{name}.png")
    bpy.ops.render.render(write_still=True)

# Glints are saved as light whose opacity is its brightness, in the colour the metal
# gives it, so the app only has to lay them over the body.
import numpy as np
pose(); r.use_border = r.use_crop_to_border = False
r.resolution_percentage = 40 if DRAFT else 60
for l in base_lights: l.hide_render = True
strip.hide_render = False
for link in list(nt.links):
    if link.to_node == bg: nt.links.remove(link)
bg.inputs[0].default_value = (0, 0, 0, 1)
glass_mat.node_tree.nodes["Principled BSDF"].inputs["Coat Weight"].default_value = 0   # the app moves the gloss on the glass itself
scene.view_settings.view_transform = "Standard"; scene.view_settings.look = "None"
for i in range(GLINTS):
    name = f"glint-{i}"
    if not wanted(name): continue
    x = (i - (GLINTS - 1) / 2) * 2.1
    strip.location.x = x; strip.rotation_euler.y = math.radians(-14)
    path = os.path.join(OUT, f"{FINISH}-{name}.png"); r.filepath = path
    bpy.ops.render.render(write_still=True)
    im = bpy.data.images.load(path, check_existing=False); w, h = im.size
    px_ = np.empty(w * h * 4, np.float32); im.pixels.foreach_get(px_); px_ = px_.reshape(-1, 4)
    lum = px_[:, :3].max(axis=1) * px_[:, 3]
    out = np.ones_like(px_); out[:, 3] = np.clip(lum, 0, 1)
    # Where the light is faint its colour is only noise, so there the average of the patch around it stands in.
    rgb = px_[:, :3] / np.maximum(px_[:, :3].max(axis=1, keepdims=True), 1e-4)
    P = 16; tall, wide = -(-h // P) * P, -(-w // P) * P
    lit = np.pad((px_[:, :3] * px_[:, 3:]).reshape(h, w, 3), ((0, tall - h), (0, wide - w), (0, 0)), "edge")
    patch = lit.reshape(tall // P, P, wide // P, P, 3).mean(axis=(1, 3)) + 1e-5
    patch = (patch / patch.max(axis=2, keepdims=True)).repeat(P, 0).repeat(P, 1)[:h, :w].reshape(-1, 3)
    sure = np.clip((lum[:, None] - 0.10) / 0.25, 0, 1)
    out[:, :3] = np.clip(patch + (rgb - patch) * sure, 0, 1)
    im.pixels.foreach_set(out.ravel()); im.filepath_raw = path; im.file_format = "PNG"; im.save()
    print("GLINT", name, float(lum.max()), float(lum.mean()))
