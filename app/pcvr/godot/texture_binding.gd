extends "res://scripts/pair_texture_binding.gd"
## VideoStreamFFmpeg owns this texture. Never install its RID into the
## native wrapper fields released by the Android binding.
func color_texture() -> RID:
	if material:
		var texture: Variant = material.get_shader_parameter("color_texture")
		if texture is Texture2D: return texture.get_rid()
	return RID()

func share_with(target: ShaderMaterial, parameters: Dictionary = {}, portrait: bool = false, shader_override: Shader = null) -> void:
	super.share_with(target,parameters,portrait,shader_override)
	if not material or layer: return
	for key in ["alpha_texture","portrait_texture"]:
		var image: Variant = material.get_shader_parameter(key)
		RenderingServer.material_set_param(target.get_rid(),key,image.get_rid() if image is Texture2D else null)

func detach_windows() -> void:
	for consumer in _consumers.duplicate():
		unshare(consumer)
	material = null
