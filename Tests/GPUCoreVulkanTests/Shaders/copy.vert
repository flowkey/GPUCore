#version 450
layout(location = 0) out vec2 textureCoordinate;
void main() {
    vec2 corner = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
    vec2 clipPosition = corner * 2.0 - 1.0;
    textureCoordinate = vec2(clipPosition.x * 0.5 + 0.5, 0.5 - clipPosition.y * 0.5);
    gl_Position = vec4(clipPosition, 0.0, 1.0);
}
