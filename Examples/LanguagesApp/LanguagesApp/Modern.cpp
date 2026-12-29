#include <algorithm>
#include <concepts>
#include <numeric>
#include <span>
#include <vector>

extern "C" int modern_evens(int limit);

static_assert(__cplusplus >= 202002L, "The project asks for C++20");

template <std::integral Number>
static int evens(std::span<const Number> numbers) {
    return static_cast<int>(std::ranges::count_if(numbers, [](Number n) { return n % 2 == 0; }));
}

int modern_evens(int limit) {
    std::vector<int> numbers(limit);
    std::iota(numbers.begin(), numbers.end(), 1);
    return evens(std::span<const int>(numbers));
}
