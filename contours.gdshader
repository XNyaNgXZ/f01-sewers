shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never;

// Рабочий буфер глубины за кадр. У плоской грани глубина экрана линейна.
// Вторая разность оставляет изгибы и силуэты, не проявляя сетку треугольников.
uniform sampler2D depth_buffer : hint_depth_texture, repeat_disable, filter_nearest;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	vec2 pixel = 1.0 / VIEWPORT_SIZE;
	float z = texture(depth_buffer, SCREEN_UV).r;
	float left = texture(depth_buffer, SCREEN_UV - vec2(pixel.x, 0)).r;
	float right = texture(depth_buffer, SCREEN_UV + vec2(pixel.x, 0)).r;
	float up = texture(depth_buffer, SCREEN_UV - vec2(0, pixel.y)).r;
	float down = texture(depth_buffer, SCREEN_UV + vec2(0, pixel.y)).r;
	vec2 bend = abs(vec2(left + right, up + down) - 2.0 * z);
	float edge = max(bend.x, bend.y) * VIEWPORT_SIZE.y / max(z, 0.0001);
	ALBEDO = vec3(0.40);
	ALPHA = smoothstep(0.10, 1.15, edge) * 0.87;
}
