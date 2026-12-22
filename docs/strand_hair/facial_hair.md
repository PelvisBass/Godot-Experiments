# Facial Hair Architecture (Beards, Mustaches, Goatees & Stubble)

The strand hair system supports **simultaneous scalp hair + facial hair** on the same character inside the **same single Vulkan compute batch** by mounting a second `StrandHairGroom` node with `profile.is_facial_hair = true`.

---

## How it is made

Beards, stubble and the short cuts (pompadour, crew cut, fade, buzz cut) share `strand_hair_short_generator.gd`. See
[short_hair.md](short_hair.md) for the parts they have in common. Only for the face:

- **Where hair grows** comes from landmarks of the head (`face_nose_base_y`, `face_mouth_y`, `face_chin_y`, ...) and is
  evaluated on a map of the real skin around the jaw: density, length and part for each of 168 x 168 cells.
- **Two parts**, moustache and beard, so that strands are never drawn between guides on both sides of the mouth.
- **Colliders**: the beard uses the same body field as the scalp hair and switches the simple skull guard off.
- **Volume grid** is centred on `face_center`, so long beards keep their volume.
- **Skin tint**: a thin, soft shadow mesh lies on the skin below the beard. It replaces the scalp cap.

## Presets (8)

| Preset | Look | Strands |
| :--- | :--- | :---: |
| `STUBBLE_HEAVY` | A few days of growth, thinning out at cheek and neck | 20,480 |
| `CHEVRON_MUSTACHE` | Full moustache over the upper lip | 8,192 |
| `HANDLEBAR_MUSTACHE` | Parted, with upturned waxed tips | 8,192 |
| `GOATEE_VAN_DYKE` | Moustache, soul patch and pointed chin beard | 14,336 |
| `SHORT_BOXED_BEARD` | Short full beard with clean edges | 32,768 |
| `MUTTON_CHOPS` | Bushy cheeks joined to the moustache, bare chin | 26,624 |
| `FULL_LUMBERJACK` | Thick full beard | 32,768 |
| `VIKING_LONG_BEARD` | Long beard that hangs on the chest and swings | 32,768 |

---

## Usage in a Fresh Godot 4.8 Project

```gdscript
# Attach a second StrandHairGroom to the same Head BoneAttachment3D!
var beard_groom := StrandHairGroom.new()
beard_groom.auto_create_default_colliders = false
beard_groom.colliders = [body_field_collider] # with spheres and capsules, use neck and chest only
head_bone_attachment.add_child(beard_groom)

var beard_profile := StrandHairProfile.create_facial_preset(
    StrandHairProfile.FacialStyle.FULL_LUMBERJACK,
    0.50, # melanin
    0.30  # redness
)
# Optional: populate face_center, face_radius_map, and face_* landmarks from your head mesh
beard_groom.set_profile(beard_profile)
```

Both the scalp `StrandHairGroom` and the facial `StrandHairGroom` automatically register with the same `StrandHairManager` and simulate together in **one Vulkan compute batch** (and share the exact same TAA double-buffered motion-vector pipeline, stylized cel shader toggle, and interactive 3D hand brush!).
