#include <iostream>
#include <vector>
#include <string>
#include <ctime>
#include <cstdint>
#include <cstring>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include "k.h"

inline J now_kdb_nanos() {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    constexpr J EPOCH_DIFF_SEC = 946684800LL; // 1970-01-01 to 2000-01-01
    return (static_cast<J>(ts.tv_sec) - EPOCH_DIFF_SEC) * 1000000000LL + ts.tv_nsec;
}

inline const char* next_field(const char* p, const char* end, char delim,
                              const char*& f_start, const char*& f_end) {
    f_start = p;
    while (p < end && *p != delim && *p != '\n' && *p != '\r') ++p;
    f_end = p;
    return (p < end && *p == delim) ? p + 1 : p;
}

inline double parse_double_fast(const char* s, const char* e) {
    if (s >= e) return 0.0;
    bool neg = false;
    if (*s == '-') { neg = true; ++s; }
    else if (*s == '+') { ++s; }

    double val = 0.0;
    while (s < e && static_cast<unsigned>(*s - '0') < 10u) {
        val = val * 10.0 + (*s - '0');
        ++s;
    }
    if (s < e && *s == '.') {
        ++s;
        double frac = 0.0;
        double scale = 1.0;
        while (s < e && static_cast<unsigned>(*s - '0') < 10u) {
            frac = frac * 10.0 + (*s - '0');
            scale *= 10.0;
            ++s;
        }
        val += frac / scale;
    }
    return neg ? -val : val;
}

inline int64_t parse_int64_trunc(const char* s, const char* e) {
    if (s >= e) return 0;
    bool neg = false;
    if (*s == '-') { neg = true; ++s; }
    else if (*s == '+') { ++s; }

    int64_t val = 0;
    while (s < e && static_cast<unsigned>(*s - '0') < 10u) {
        val = val * 10 + (*s - '0');
        ++s;
    }
    // Stops cleanly at '.' for fractional volumes like ".1556" -> 0
    return neg ? -val : val;
}

struct TradeRow {
    char sym[16];
    double price;
    int64_t size;
    int64_t seq;
};

struct QuoteRow {
    char sym[16];
    double bid;
    double ask;
    int64_t bidSize;
    int64_t askSize;
    int64_t seq;
};

inline void copy_sym(char dst[16], const char* s, const char* e) {
    size_t len = static_cast<size_t>(e - s);
    if (len > 15) len = 15;
    std::memcpy(dst, s, len);
    dst[len] = '\0';
}

void publish_trades(I handle, const std::vector<TradeRow>& batch) {
    if (batch.empty()) return;
    J n = static_cast<J>(batch.size());
    K syms = ktn(KS, n), prices = ktn(KF, n), sizes = ktn(KJ, n);
    K sendTs = ktn(KP, n), seqs = ktn(KJ, n);

    J ts = now_kdb_nanos();
    for (J i = 0; i < n; ++i) {
        kS(syms)[i]   = ss(const_cast<S>(batch[i].sym));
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
        kS(syms)[i]   = ss(const_cast<S>(batch[i].sym));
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
    std::ios::sync_with_stdio(false);
    if (argc < 3) return 1;

    const std::string mode = argv[1];
    const char* filepath = argv[2];
    const I port = (argc >= 4) ? std::stoi(argv[3]) : 5010;
    const size_t batch_size = (argc >= 5) ? std::stoull(argv[4]) : 1000;

    if (mode != "trade" && mode != "quote") return 1;

    I handle = khp((S)"", port);
    if (handle <= 0) {
        std::cerr << "Failed to connect to /tmp/kx." << port << " (err=" << handle << ")\n";
        return 1;
    }

    int fd = ::open(filepath, O_RDONLY);
    if (fd < 0) {
        std::cerr << "Could not open file: " << filepath << "\n";
        kclose(handle);
        return 1;
    }

    struct stat st;
    if (::fstat(fd, &st) != 0 || st.st_size <= 0) {
        std::cerr << "Empty or unreadable file: " << filepath << "\n";
        ::close(fd);
        kclose(handle);
        return 1;
    }

    const size_t file_size = static_cast<size_t>(st.st_size);
    const char* data = static_cast<const char*>(
        ::mmap(nullptr, file_size, PROT_READ, MAP_PRIVATE, fd, 0)
    );
    if (data == MAP_FAILED) {
        std::cerr << "mmap failed for: " << filepath << "\n";
        ::close(fd);
        kclose(handle);
        return 1;
    }
    ::madvise(const_cast<char*>(data), file_size, MADV_SEQUENTIAL);

    std::cout << "[INFO] File loaded: " << filepath << std::endl;

    const char* p = data;
    const char* const end = data + file_size;

    // Detect delimiter from header line and skip header
    const char* nl = static_cast<const char*>(std::memchr(p, '\n', static_cast<size_t>(end - p)));
    if (!nl) {
        ::munmap(const_cast<char*>(data), file_size);
        ::close(fd);
        kclose(handle);
        return 0;
    }
    const char delim = (std::memchr(p, '|', static_cast<size_t>(nl - p)) != nullptr) ? '|' : ',';
    p = nl + 1;

    std::vector<TradeRow> t_batch;
    std::vector<QuoteRow> q_batch;
    t_batch.reserve(batch_size);
    q_batch.reserve(batch_size);
    int64_t seq = 0;

    if (mode == "trade") {
        // Time|Exchange|Symbol|Sale Condition|Trade Volume|Trade Price|...
        while (p < end) {
            const char* line_end = static_cast<const char*>(
                std::memchr(p, '\n', static_cast<size_t>(end - p))
            );
            const char* row_end = line_end ? line_end : end;
            if (row_end > p && *(row_end - 1) == '\r') --row_end;

            if (row_end > p) {
                const char* c = p;
                const char *fs, *fe;
                const char *sym_s = nullptr, *sym_e = nullptr;
                const char *vol_s = nullptr, *vol_e = nullptr;
                const char *px_s  = nullptr, *px_e  = nullptr;

                // col 0: Time, col 1: Exchange
                c = next_field(c, row_end, delim, fs, fe);
                c = next_field(c, row_end, delim, fs, fe);
                // col 2: Symbol
                c = next_field(c, row_end, delim, sym_s, sym_e);
                // col 3: Sale Condition
                c = next_field(c, row_end, delim, fs, fe);
                // col 4: Trade Volume
                c = next_field(c, row_end, delim, vol_s, vol_e);
                // col 5: Trade Price
                c = next_field(c, row_end, delim, px_s, px_e);

                if (sym_s && vol_s && px_s) {
                    TradeRow row;
                    copy_sym(row.sym, sym_s, sym_e);
                    row.size  = parse_int64_trunc(vol_s, vol_e);
                    row.price = parse_double_fast(px_s, px_e);
                    row.seq   = ++seq;
                    t_batch.push_back(row);

                    if (t_batch.size() >= batch_size) {
                        publish_trades(handle, t_batch);
                        t_batch.clear();
                    }
                }
            }
            p = line_end ? (line_end + 1) : end;
        }
        if (!t_batch.empty()) publish_trades(handle, t_batch);
    } else {
        // Time|Exchange|Symbol|Bid_Price|Bid_Size|Offer_Price|Offer_Size|...
        while (p < end) {
            const char* line_end = static_cast<const char*>(
                std::memchr(p, '\n', static_cast<size_t>(end - p))
            );
            const char* row_end = line_end ? line_end : end;
            if (row_end > p && *(row_end - 1) == '\r') --row_end;

            if (row_end > p) {
                const char* c = p;
                const char *fs, *fe;
                const char *sym_s = nullptr, *sym_e = nullptr;
                const char *bid_s = nullptr, *bid_e = nullptr;
                const char *bsz_s = nullptr, *bsz_e = nullptr;
                const char *ask_s = nullptr, *ask_e = nullptr;
                const char *asz_s = nullptr, *asz_e = nullptr;

                // col 0: Time, col 1: Exchange
                c = next_field(c, row_end, delim, fs, fe);
                c = next_field(c, row_end, delim, fs, fe);
                // col 2: Symbol
                c = next_field(c, row_end, delim, sym_s, sym_e);
                // col 3: Bid_Price, col 4: Bid_Size
                c = next_field(c, row_end, delim, bid_s, bid_e);
                c = next_field(c, row_end, delim, bsz_s, bsz_e);
                // col 5: Offer_Price, col 6: Offer_Size
                c = next_field(c, row_end, delim, ask_s, ask_e);
                c = next_field(c, row_end, delim, asz_s, asz_e);

                if (sym_s && bid_s && bsz_s && ask_s && asz_s) {
                    QuoteRow row;
                    copy_sym(row.sym, sym_s, sym_e);
                    row.bid     = parse_double_fast(bid_s, bid_e);
                    row.bidSize = parse_int64_trunc(bsz_s, bsz_e);
                    row.ask     = parse_double_fast(ask_s, ask_e);
                    row.askSize = parse_int64_trunc(asz_s, asz_e);
                    row.seq     = ++seq;
                    q_batch.push_back(row);

                    if (q_batch.size() >= batch_size) {
                        publish_quotes(handle, q_batch);
                        q_batch.clear();
                    }
                }
            }
            p = line_end ? (line_end + 1) : end;
        }
        if (!q_batch.empty()) publish_quotes(handle, q_batch);
    }

    ::munmap(const_cast<char*>(data), file_size);
    ::close(fd);
    kclose(handle);
    return 0;
}
