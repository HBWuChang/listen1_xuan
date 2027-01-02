#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

// Keep this order in sync with _Wa1veTrackPainter._paintShader.
uniform vec4 uColor;
uniform float uCenterY;
uniform float uFrequency;
uniform float uPhase;
uniform float uAmplitude;
uniform float uHalfWidth;
uniform float uPixel;

out vec4 fragColor;

void main() {
    vec2 p = FlutterFragCoord().xy;
    // Positive phase moves the wave left, just like translating the path.
    float angle = p.x * uFrequency + uPhase;
    float dy = p.y - uCenterY - uAmplitude * sin(angle);
    float slope = uAmplitude * uFrequency * cos(angle);
    // Project onto the local normal so sloping sections keep their thickness.
    float d = abs(dy) * inversesqrt(1.0 + slope * slope);
    // Approximate pixel coverage, including strokes thinner than one pixel.
    float coverage = clamp((uHalfWidth - d) / uPixel + 0.5,
                           0.0, min(1.0, 2.0 * uHalfWidth / uPixel));
    fragColor = vec4(uColor.rgb, 1.0) * (uColor.a * coverage);
}
