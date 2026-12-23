#include <iostream>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <ctime>
#include <cstdint>
#include <cstdlib>
#include <cerrno>
#include "k.h"

inline J now_kdb_nanos() {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    constexpr J EPOCH_DIFF_SEC = 946684800LL; // 1970-01-01 to 2000-01-01
    return (static_cast<J>(ts.tv_sec) - EPOCH_DIFF_SEC) * 1000000000LL + ts.tv_nsec;
}

inline int64_t now_mono_nanos() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return static_cast<int64_t>(ts.tv_sec) * 1000000000LL + ts.tv_nsec;
}

inline void sleep_until_mono(int64_t target_ns) {
    struct timespec ts;
    ts.tv_sec  = target_ns / 1000000000LL;
    ts.tv_nsec = target_ns % 1000000000LL;
    while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, nullptr) == EINTR) {}
}

uint64_t get_target_rate() {
    const char* env = std::getenv("TARGET_ROWS_PER_SEC");
    if (!env || env[0] == '\0') return 0;
    try {
        long long val = std::stoll(env);
        return (val > 0) ? static_cast<uint64_t>(val) : 0;
    } catch (...) {
        return 0;
    }
}

struct TradeRow {
    std::string sym;
    double price;
    int64_t size;
    int64_t seq;
};

struct QuoteRow {
    std::string sym;
    double bid;
    double ask;
    int64_t bidSize;
    int64_t askSize;
    int64_t seq;
};

void publish_trades(I handle, const std::vector<TradeRow>& batch) {
    if (batch.empty()) return;
    J n = static_cast<J>(batch.size());
    K syms = ktn(KS, n), prices = ktn(KF, n), sizes = ktn(KJ, n);
    K sendTs = ktn(KP, n), seqs = ktn(KJ, n);

    J ts = now_kdb_nanos();
    for (J i = 0; i < n; ++i) {
        kS(syms)[i]   = ss(const_cast<S>(batch[i].sym.c_str()));
        kF(prices)[i] = batch[i].price;
        kJ(sizes)[i]  = batch[i].size;
        kJ(sendTs)[i] = ts;
        kJ(seqs)[i]   = batch[i].seq;
    }
    K data = knk(5, syms, prices, sizes, sendTs, seqs);
    k(-handle, (S)".u.upd", ks((S)"trade"), data, (K)0);
}

void publish_quotes(I handle, const std::vector<QuoteRow>& batch) {
    if (batch.empty()) return;
    J n = static_cast<J>(batch.size());
    K syms = ktn(KS, n), bids = ktn(KF, n), asks = ktn(KF, n);
    K bSizes = ktn(KJ, n), aSizes = ktn(KJ, n);
    K sendTs = ktn(KP, n), seqs = ktn(KJ, n);

    J ts = now_kdb_nanos();
    for (J i = 0; i < n; ++i) {
        kS(syms)[i]   = ss(const_cast<S>(batch[i].sym.c_str()));
        kF(bids)[i]   = batch[i].bid;
        kF(asks)[i]   = batch[i].ask;
        kJ(bSizes)[i] = batch[i].bidSize;
        kJ(aSizes)[i] = batch[i].askSize;
        kJ(sendTs)[i] = ts;
        kJ(seqs)[i]   = batch[i].seq;
    }
    K data = knk(7, syms, bids, asks, bSizes, aSizes, sendTs, seqs);
    k(-handle, (S)".u.upd", ks((S)"quote"), data, (K)0);
}

int main(int argc, char* argv[]) {
    if (argc < 3) {
        std::cerr << "Usage: " << argv[0] << " <trade|quote> <taq_file> [port=5010] [batch_size=1000]\n"
                  << "Env:   TARGET_ROWS_PER_SEC (0 or unset = unthrottled)\n";
        return 1;
    }

    const std::string mode = argv[1];
    const std::string filepath = argv[2];
    const I port = (argc >= 4) ? std::stoi(argv[3]) : 5010;
    const size_t batch_size = (argc >= 5) ? std::stoull(argv[4]) : 1000;
    const uint64_t target_rate = get_target_rate();

    if (mode != "trade" && mode != "quote") {
        std::cerr << "Mode must be 'trade' or 'quote'\n";
        return 1;
    }

    I handle = khp((S)"", port);
    if (handle <= 0) {
        std::cerr << "Failed to connect to /tmp/kx." << port << " (err=" << handle << ")\n";
        return 1;
    }
    std::cout << "[INFO] Connected to /tmp/kx." << port << " (handle=" << handle << ")" << std::endl;

    std::ifstream file(filepath);
    if (!file.is_open()) {
        std::cerr << "Could not open file: " << filepath << "\n";
        kclose(handle);
        return 1;
    }

    std::vector<TradeRow> t_batch;
    std::vector<QuoteRow> q_batch;
    t_batch.reserve(batch_size);
    q_batch.reserve(batch_size);

    std::string line;
    int64_t seq = 0;
    int64_t skipped = 0;
    bool logged_start = false;
    const int64_t start_ns = (target_rate > 0) ? now_mono_nanos() : 0;

    auto pace_if_needed = [&]() {
        if (target_rate > 0) {
            int64_t target_ns = start_ns +
                static_cast<int64_t>((static_cast<__int128>(seq) * 1000000000LL) / target_rate);
            if (target_ns > now_mono_nanos()) sleep_until_mono(target_ns);
        }
    };

    // Skip header
    if (std::getline(file, line)) {
        std::cout << "[INFO] File loaded: " << filepath << " | Header: " << line << std::endl;
    }
    std::cout << "[INFO] Starting to parse and send " << mode << " data now..." << std::endl;

    while (std::getline(file, line)) {
        if (line.empty()) continue;

        std::stringstream ss_line(line);
        std::string field;
        std::vector<std::string> cols;
        char delim = (line.find('|') != std::string::npos) ? '|' : ',';
        while (std::getline(ss_line, field, delim)) cols.push_back(field);

        try {
            if (mode == "trade") {
                // Time|Exchange|Symbol|Sale Condition|Trade Volume|Trade Price|...
                if (cols.size() < 6) continue;
                std::string sym = cols[2];
                int64_t size    = static_cast<int64_t>(std::stod(cols[4])); // handles fractional vol e.g. .1556
                double price    = std::stod(cols[5]);

                t_batch.push_back({sym, price, size, ++seq});
                if (t_batch.size() >= batch_size) {
                    if (!logged_start) {
                        std::cout << "[INFO] Sending first trade batch (" << t_batch.size() << " rows)..." << std::endl;
                        logged_start = true;
                    }
                    pace_if_needed();
                    publish_trades(handle, t_batch);
                    t_batch.clear();
                    if (seq % 100000 == 0) {
                        std::cout << "[INFO] Sent " << seq << " trade rows..." << std::endl;
                    }
                }
            } else {
                // Time|Exchange|Symbol|Bid_Price|Bid_Size|Offer_Price|Offer_Size|...
                if (cols.size() < 7) continue;
                std::string sym = cols[2];
                double bid      = std::stod(cols[3]);
                int64_t bidSize = static_cast<int64_t>(std::stod(cols[4]));
                double ask      = std::stod(cols[5]);
                int64_t askSize = static_cast<int64_t>(std::stod(cols[6]));

                q_batch.push_back({sym, bid, ask, bidSize, askSize, ++seq});
                if (q_batch.size() >= batch_size) {
                    if (!logged_start) {
                        std::cout << "[INFO] Sending first quote batch (" << q_batch.size() << " rows)..." << std::endl;
                        logged_start = true;
                    }
                    pace_if_needed();
                    publish_quotes(handle, q_batch);
                    q_batch.clear();
                    if (seq % 100000 == 0) {
                        std::cout << "[INFO] Sent " << seq << " quote rows..." << std::endl;
                    }
                }
            }
        } catch (const std::exception& e) {
            ++skipped;
            if (skipped <= 3) {
                std::cerr << "[WARN] Parse error (row skipped #" << skipped << "): "
                          << e.what() << " | line=" << line << std::endl;
            }
            continue;
        }
    }

    if (mode == "trade" && !t_batch.empty()) { pace_if_needed(); publish_trades(handle, t_batch); }
    if (mode == "quote" && !q_batch.empty()) { pace_if_needed(); publish_quotes(handle, q_batch); }

    std::cout << "Published " << seq << " " << mode << " rows (skipped " << skipped << ")." << std::endl;
    kclose(handle);
    return 0;
}
