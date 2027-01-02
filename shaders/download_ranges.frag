#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

// Premultiplied colors, then the physical pixel width in logical units.
uniform vec4 uTrack;
uniform vec4 uComplete;
uniform vec4 uActive;
uniform float uPixel;
uniform float uCount;
// xy = written interval, zw = weights for complete / active.
uniform vec4 uRanges[16];

out vec4 fragColor;

void main() {
    float x = FlutterFragCoord().x;
    float left = x - 0.5 * uPixel;
    float right = x + 0.5 * uPixel;
    vec2 coverage = vec2(0.0);
    for (int i = 0; i < 16; ++i) {
        if (float(i) >= uCount) break;
        vec4 r = uRanges[i];
        // A small chunk may occupy only a fraction of a physical pixel.
        float overlap = max(0.0, min(right, r.y) - max(left, r.x));
        coverage += r.zw * (overlap / uPixel);
    }
    fragColor = uComplete * coverage.x + uActive * coverage.y
        + uTrack * max(0.0, 1.0 - coverage.x - coverage.y);
}
