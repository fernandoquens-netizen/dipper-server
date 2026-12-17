import bpy
import os
import mathutils

def log(msg):
    print(f"[ASSEMBLE_DIPPER] {msg}")

log("Starting assembling Dipper script...")

# Clear existing scene
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()

assets_dir = bpy.path.abspath("//assets")
if not os.path.exists(assets_dir):
    assets_dir = os.path.abspath("assets")

log(f"Assets directory: {assets_dir}")

# 1. Import idle.fbx (base character with skeleton, scale 0.01 to match meters)
idle_path = os.path.join(assets_dir, "idle.fbx")
log(f"Importing {idle_path}")
bpy.ops.import_scene.fbx(filepath=idle_path, global_scale=0.01)

idle_armature = None
idle_mesh = None
for obj in bpy.context.scene.objects:
    if obj.type == 'ARMATURE':
        idle_armature = obj
    elif obj.type == 'MESH':
        idle_mesh = obj

log(f"Idle armature: {idle_armature}, mesh: {idle_mesh}")

idle_action = None
if idle_armature and idle_armature.animation_data and idle_armature.animation_data.action:
    idle_action = idle_armature.animation_data.action
    idle_action.name = "Idle"
    idle_action.use_fake_user = True
log(f"Idle action: {idle_action}")

# 2. Import dipper.glb to get target height and materials/textures
dipper_path = os.path.join(assets_dir, "dipper.glb")
log(f"Importing {dipper_path}")
bpy.ops.import_scene.gltf(filepath=dipper_path)

dipper_materials = []
dipper_mesh = None
min_z = float('inf')
max_z = float('-inf')

for obj in list(bpy.context.scene.objects):
    if obj != idle_armature and obj != idle_mesh:
        if obj.type == 'MESH':
            dipper_mesh = obj
            for slot in obj.material_slots:
                if slot.material and slot.material not in dipper_materials:
                    dipper_materials.append(slot.material)
            box = [mathutils.Vector(c) for c in obj.bound_box]
            for v in [obj.matrix_world @ c for c in box]:
                if v.z < min_z: min_z = v.z
                if v.z > max_z: max_z = v.z

if max_z > min_z:
    dipper_height = max_z - min_z
else:
    dipper_height = 1.96

log(f"Dipper model height: {dipper_height:.3f}, found materials: {len(dipper_materials)}")

# Transfer materials to idle_mesh
if idle_mesh and dipper_materials:
    idle_mesh.data.materials.clear()
    for mat in dipper_materials:
        idle_mesh.data.materials.append(mat)
    log("Transferred materials from dipper.glb to idle mesh.")

# 3. Import walk.fbx, run.fbx, jump.fbx, extract animations
anim_files = [("Walk", "walk.fbx"), ("Run", "run.fbx"), ("Jump", "jump.fbx")]
actions = {"Idle": idle_action} if idle_action else {}

for anim_name, filename in anim_files:
    filepath = os.path.join(assets_dir, filename)
    log(f"Importing animation from {filename}")
    
    before_objs = set(bpy.context.scene.objects)
    bpy.ops.import_scene.fbx(filepath=filepath, global_scale=0.01)
    after_objs = set(bpy.context.scene.objects)
    new_objs = after_objs - before_objs
    
    imported_armature = None
    imported_action = None
    
    for obj in new_objs:
        if obj.type == 'ARMATURE':
            imported_armature = obj
            if obj.animation_data and obj.animation_data.action:
                imported_action = obj.animation_data.action
        elif obj.type == 'MESH':
            bpy.data.objects.remove(obj, do_unlink=True)
            
    if imported_armature:
        if not imported_action and imported_armature.animation_data:
            imported_action = imported_armature.animation_data.action
            
        if imported_action:
            imported_action.name = anim_name
            imported_action.use_fake_user = True
            actions[anim_name] = imported_action
            log(f"Extracted action '{anim_name}'")
            
        bpy.data.objects.remove(imported_armature, do_unlink=True)

log(f"All extracted actions: {list(actions.keys())}")

# Assign idle action back to idle_armature
if idle_armature:
    if not idle_armature.animation_data:
        idle_armature.animation_data_create()
    if "Idle" in actions:
        idle_armature.animation_data.action = actions["Idle"]

# 4. Normalize scale: match height with dipper model
if idle_armature and idle_mesh:
    depsgraph = bpy.context.evaluated_depsgraph_get()
    eval_mesh = idle_mesh.evaluated_get(depsgraph)
    box = [mathutils.Vector(c) for c in eval_mesh.bound_box]
    v_world = [idle_armature.matrix_world @ c for c in box]
    idle_height = max(v.z for v in v_world) - min(v.z for v in v_world)
    
    if idle_height > 0:
        scale_factor = dipper_height / idle_height
        log(f"Scaling character by factor {scale_factor:.3f} (Idle height: {idle_height:.3f} -> Dipper height: {dipper_height:.3f})")
        idle_armature.scale = (scale_factor, scale_factor, scale_factor)
        bpy.context.view_layer.objects.active = idle_armature
        bpy.ops.object.transform_apply(scale=True, location=False, rotation=False)

# Clean up dipper static objects
for obj in list(bpy.context.scene.objects):
    if obj != idle_armature and obj != idle_mesh:
        bpy.data.objects.remove(obj, do_unlink=True)

# 5. Export to assets/dipper_animated.glb
output_path = os.path.join(assets_dir, "dipper_animated.glb")
log(f"Exporting to {output_path}")

bpy.ops.object.select_all(action='DESELECT')
idle_armature.select_set(True)
if idle_mesh:
    idle_mesh.select_set(True)
bpy.context.view_layer.objects.active = idle_armature

bpy.ops.export_scene.gltf(
    filepath=output_path,
    export_format='GLB',
    export_animations=True,
    export_current_frame=False,
    export_reset_pose_bones=True
)

log("Export completed successfully!")
