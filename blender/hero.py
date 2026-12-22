"""Studio shots for the README, built from the .blend files script/render.sh leaves in WORK.

  blender -b -P blender/hero.py -- --blends renders --screens shots --shot lineup --out docs/hero.png [--draft]

A screen picture is a 4:3 PNG of the LCD, named in SHOTS below.
"""
import bpy, math, sys, os
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
def arg(name, default=None): return argv[argv.index(name) + 1] if name in argv else default
BLENDS, SCREENS, OUT, DRAFT = os.path.abspath(arg("--blends")), os.path.abspath(arg("--screens")), os.path.abspath(arg("--out")), "--draft" in argv

H, D = 10.35, 1.05
GLASS_Z, LCD_W, LCD_H = H / 2 - 0.34 - 4.28 / 2, 5.08, 3.81
# finish, screen, x, y, turn, lean, roll (cm, degrees)
SHOTS = {
    "lineup": dict(size=(2400, 1080), lens=56, cam=(0, -66, 8.2), look=(0, 0, 4.75), stop=11, focus=(0, -2, 6), sky=1.25, paper=(0.86, 0.835, 0.80), devices=[
        ("gold", "albums", -18.0, 3.2, -20, 0, 0), ("blue", "now2", -10.8, 1.0, -13, 0, 0), ("black", "flow", -3.6, 0, -5, 0, 0),
        ("silver", "now4", 3.6, 0, 5, 0, 0), ("red", "home", 10.8, 1.0, 13, 0, 0), ("green", "now1", 18.0, 3.2, 20, 0, 0)]),
    "detail": dict(size=(2400, 1200), lens=54, cam=(-11, -24, 3.2), look=(1.1, 0, 5.75), stop=4.5, focus=(-0.6, -0.6, 4.6), sky=0.16, strip=1, paper=(0.05, 0.05, 0.055), devices=[
        ("black", "now3", -3.0, 0, 4, 0, 0), ("red", "flow", 5.4, 3.4, -6, 0, 0)]),
}
shot = SHOTS[arg("--shot", "lineup")]

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene; col = scene.collection

def device(finish, screen, x, y, turn, lean, roll):
    with bpy.data.libraries.load(os.path.join(BLENDS, finish + ".blend")) as (src, dst): dst.objects = src.objects
    base = bpy.data.objects.new(finish, None); col.objects.link(base)
    for o in dst.objects:
        if o.type in ("LIGHT", "CAMERA"): bpy.data.objects.remove(o); continue
        col.objects.link(o)
        if not o.parent: o.parent = base
    # The app's own picture, lit from behind, with the glass's gloss on top.
    me = bpy.data.meshes.new("LCD"); w, h, f = LCD_W / 2, LCD_H / 2, -D / 2 - 0.004
    me.from_pydata([(-w, f, GLASS_Z - h), (w, f, GLASS_Z - h), (w, f, GLASS_Z + h), (-w, f, GLASS_Z + h)], [], [(0, 1, 2, 3)])
    uv = me.uv_layers.new()
    for i, c in enumerate(((0, 0), (1, 0), (1, 1), (0, 1))): uv.data[i].uv = c
    m = bpy.data.materials.new("LCD"); m.use_nodes = True; nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    t = nt.nodes.new("ShaderNodeTexImage"); t.image = bpy.data.images.load(os.path.join(SCREENS, screen + ".png")); t.interpolation = "Cubic"
    nt.links.new(t.outputs[0], b.inputs["Emission Color"]); b.inputs["Emission Strength"].default_value = 1.15
    b.inputs["Base Color"].default_value = (0, 0, 0, 1); b.inputs["Specular IOR Level"].default_value = 0.35; b.inputs["Roughness"].default_value = 0.08
    me.materials.append(m)
    o = bpy.data.objects.new("LCD", me); col.objects.link(o); o.parent = base
    base.location = (x, y, H / 2); base.rotation_euler = (math.radians(lean), math.radians(roll), math.radians(turn))

for d in shot["devices"]: device(*d)

# A paper sweep: floor, curve, wall.
pts = [(-60, 0), (22, 0)] + [(22 + 14 * math.sin(math.radians(a)), 14 - 14 * math.cos(math.radians(a))) for a in range(6, 91, 6)] + [(36, 90)]
me = bpy.data.meshes.new("Sweep"); vs = [(x, y, z) for y, z in pts for x in (-150, 150)]
me.from_pydata(vs, [], [(2 * i, 2 * i + 1, 2 * i + 3, 2 * i + 2) for i in range(len(pts) - 1)])
for p in me.polygons: p.use_smooth = True
paper = bpy.data.materials.new("Paper"); paper.use_nodes = True; b = paper.node_tree.nodes["Principled BSDF"]
b.inputs["Base Color"].default_value = (*shot["paper"], 1); b.inputs["Roughness"].default_value = 0.34; b.inputs["Specular IOR Level"].default_value = 0.35
me.materials.append(paper); col.objects.link(bpy.data.objects.new("Sweep", me))

def area(loc, size, power, target, color=(1, 1, 1)):
    l = bpy.data.lights.new("Light", "AREA"); l.shape = "RECTANGLE"; l.size, l.size_y = size; l.energy = power; l.color = color
    o = bpy.data.objects.new("Light", l); col.objects.link(o); o.location = loc
    o.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
k = shot["sky"]
area((-26, -30, 44), (34, 22), 21000 * k, (0, 0, 3), (1, 0.97, 0.93))
area((44, -12, 20), (8, 34), 7000 * k, (0, 0, 5), (0.93, 0.96, 1))
area((-44, -8, 14), (6, 34), 6000 * k, (0, 0, 5))
area((0, 6, 50), (70, 10), 9000 * k, (0, 8, 0))
if "strip" in shot:      # one tall strip light raking the metal, like the app's own glints
    area((-15, -16, 12), (2.2, 26), 5200, (0, 0, 5)); area((20, -3, 9), (3, 24), 5200, (0, 0, 5), (0.85, 0.92, 1))
w = bpy.data.worlds.new("W"); scene.world = w; w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (0.72, 0.74, 0.78, 1); w.node_tree.nodes["Background"].inputs[1].default_value = 0.42 * k

cam = bpy.data.cameras.new("Cam"); co = bpy.data.objects.new("Cam", cam); col.objects.link(co); scene.camera = co
co.location = shot["cam"]; co.rotation_euler = (Vector(shot["look"]) - Vector(shot["cam"])).to_track_quat("-Z", "Y").to_euler()
cam.lens = shot["lens"]; cam.dof.use_dof = True
# One unit is 10 mm here, not a metre, so the f-number has to shrink with it.
cam.dof.aperture_fstop = shot["stop"] / 100; cam.dof.focus_distance = (Vector(shot["focus"]) - Vector(shot["cam"])).length

r = scene.render; r.engine = "CYCLES"; r.resolution_x, r.resolution_y = shot["size"]; r.resolution_percentage = 40 if DRAFT else 100
r.image_settings.file_format = "PNG"; r.filepath = OUT
scene.view_settings.view_transform = "AgX"; scene.view_settings.look = "AgX - Medium High Contrast"
c = scene.cycles; c.samples = 64 if DRAFT else 256; c.use_denoising = True
prefs = bpy.context.preferences.addons["cycles"].preferences; prefs.compute_device_type = "METAL"; prefs.get_devices()
for d in prefs.devices: d.use = d.type == "METAL"
c.device = "GPU"
bpy.ops.render.render(write_still=True)
