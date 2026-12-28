#include "KitCpp.h"
#include <numeric>
#include <string>
#include <vector>

int joined_length(const char *first, const char *second) {
    std::vector<std::string> words{first, second};
    return static_cast<int>(std::accumulate(words.begin(), words.end(), std::string()).size());
}
