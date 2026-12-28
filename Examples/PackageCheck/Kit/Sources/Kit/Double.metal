#include <metal_stdlib>
using namespace metal;

kernel void double_it(device float *values [[buffer(0)]], uint i [[thread_position_in_grid]]) { values[i] *= 2; }
