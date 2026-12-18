#include "CenterFieldDSP.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <vector>

bool cf_correlate(const float *recording, int frames, const float *reference, int count, float *result) {
    if (!recording || !reference || !result || frames < count || count < 1 || frames > 8 * CFSampleRate) return false;
    int n = 1;
    while (n < frames + count) n *= 2;
    std::vector<float> x(n), y(n), zero(n), xr(n), xi(n), yr(n), yi(n);
    std::copy_n(recording, frames, x.data());
    std::copy_n(reference, count, y.data());
    auto forward = vDSP_DFT_zop_CreateSetup(nullptr, n, vDSP_DFT_FORWARD);
    if (!forward) return false;
    vDSP_DFT_Execute(forward, x.data(), zero.data(), xr.data(), xi.data());
    vDSP_DFT_Execute(forward, y.data(), zero.data(), yr.data(), yi.data());
    vDSP_DFT_DestroySetup(forward);
    for (int i = 0; i < n; ++i) {
        x[i] = xr[i] * yr[i] + xi[i] * yi[i];
        y[i] = xi[i] * yr[i] - xr[i] * yi[i];
    }
    auto inverse = vDSP_DFT_zop_CreateSetup(nullptr, n, vDSP_DFT_INVERSE);
    if (!inverse) return false;
    vDSP_DFT_Execute(inverse, x.data(), y.data(), xr.data(), xi.data());
    vDSP_DFT_DestroySetup(inverse);
    const float scale = 1.f / n;
    vDSP_vsmul(xr.data(), 1, &scale, result, 1, frames - count + 1);
    return true;
}
