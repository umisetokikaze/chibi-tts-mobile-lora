#include "fit.h"
#include <algorithm>
#include <cmath>
#include <numeric>
#include <stdexcept>

namespace chibi {
namespace {
using Matrix = std::vector<double>;

// Cholesky solves (X'X + lambda I) W = X'Y. Only the lower triangle is stored in L.
Matrix ridge(const Vec& x, const Vec& y, int n, int m, double penalty) {
    Matrix l(width * width), w(m * width);
    for (int t = 0; t < n; ++t) {
        const float* row = x.data() + t * width;
        for (int i = 0; i < width; ++i)
            for (int j = 0; j <= i; ++j) l[i * width + j] += double(row[i]) * row[j];
        for (int i = 0; i < m; ++i)
            for (int j = 0; j < width; ++j) w[i * width + j] += double(y[t * m + i]) * row[j];
    }
    for (int i = 0; i < width; ++i) {
        for (int j = 0; j <= i; ++j) {
            double v = l[i * width + j];
            for (int k = 0; k < j; ++k) v -= l[i * width + k] * l[j * width + k];
            l[i * width + j] = i == j ? std::sqrt(v + penalty * n) : v / l[j * width + j];
        }
    }
    for (int r = 0; r < m; ++r) {
        auto p = w.data() + r * width;
        for (int i = 0; i < width; ++i) {
            for (int j = 0; j < i; ++j) p[i] -= l[i * width + j] * p[j];
            p[i] /= l[i * width + i];
        }
        for (int i = width - 1; i >= 0; --i) {
            for (int j = i + 1; j < width; ++j) p[i] -= l[j * width + i] * p[j];
            p[i] /= l[i * width + i];
        }
    }
    return w;
}

// Leading eigenvectors of Y'XW, the fitted output covariance with ridge augmentation.
Vec basis(Matrix g, int m, int r) {
    Vec b(m * r);
    for (int k = 0; k < r; ++k) {
        Matrix v(m), next(m);
        int index = 0;
        for (int i = 1; i < m; ++i)
            if (g[i*m+i] > g[index*m+index]) index = i;
        if (g[index*m+index] < 1e-12) break;
        v[index] = 1;
        for (int step = 0; step < 40; ++step) {
            for (int i = 0; i < m; ++i)
                next[i] = std::inner_product(v.begin(), v.end(), g.begin() + i*m, 0.);
            for (int j = 0; j < k; ++j) {
                double dot = 0;
                for (int i = 0; i < m; ++i) dot += next[i] * b[i*r+j];
                for (int i = 0; i < m; ++i) next[i] -= dot * b[i*r+j];
            }
            double norm = std::sqrt(std::inner_product(next.begin(), next.end(), next.begin(), 0.));
            if (norm < 1e-12) return b;
            for (int i = 0; i < m; ++i) v[i] = next[i] / norm;
        }
        for (int i = 0; i < m; ++i) {
            b[i*r+k] = v[i];
            next[i] = std::inner_product(v.begin(), v.end(), g.begin() + i*m, 0.);
        }
        double eigen = std::inner_product(v.begin(), v.end(), next.begin(), 0.);
        for (int i = 0; i < m; ++i)
            for (int j = 0; j < m; ++j)
                g[i*m+j] -= next[i]*v[j] + v[i]*next[j] - eigen*v[i]*v[j];
    }
    return b;
}
}

Fit fit(const Vec& x, const Vec& y, int m, int r, double penalty) {
    int n = x.size() / width;
    if (n == 0 || x.size() % width || m < 1 || m > orders || r < 1 || r > m ||
        y.size() != size_t(n * m) || !(penalty > 0))
        throw std::invalid_argument("invalid regression dimensions or penalty");
    auto w = ridge(x, y, n, m, penalty);
    Matrix g(m*m), pred(n*m);
    for (int t = 0; t < n; ++t)
        for (int i = 0; i < m; ++i) {
            auto row = x.begin() + t*width;
            pred[t*m+i] = std::inner_product(row, row + width, w.begin() + i*width, 0.);
            for (int j = 0; j < m; ++j) g[i*m+j] += pred[t*m+i] * y[t*m+j];
        }
    auto b = basis(g, m, r);
    Vec a(r*width);
    for (int k = 0; k < r; ++k)
        for (int j = 0; j < width; ++j)
            for (int i = 0; i < m; ++i) a[k*width+j] += b[i*r+k] * w[i*width+j];
    double before = 0, after = 0;
    for (int t = 0; t < n; ++t) {
        Vec h(r);
        auto row = x.begin() + t*width;
        for (int k = 0; k < r; ++k)
            h[k] = std::inner_product(row, row + width, a.begin() + k*width, 0.f);
        for (int i = 0; i < m; ++i) {
            double target = y[t*m+i];
            double err = target - std::inner_product(h.begin(), h.end(), b.begin() + i*r, 0.f);
            before += target*target;
            after += err*err;
        }
    }
    if (!std::isfinite(after) || after > before + 1e-6)
        throw std::runtime_error("regression failed");
    return {a, b, std::sqrt(before / (n*m)), std::sqrt(after / (n*m))};
}
}
