#version 450
layout(push_constant) uniform Uniforms { vec4 color; } uniforms;
layout(location = 0) out vec4 color;
void main() {
    color = uniforms.color;
}
