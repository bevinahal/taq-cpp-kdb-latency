CXX      := g++
CXXFLAGS := -O3 -std=c++17 -DKXVER=3
LDFLAGS  := -lpthread

.PHONY: all deps clean

all: deps fh_uds_tq

deps:
	@test -f k.h || curl -sLO https://raw.githubusercontent.com/KxSystems/kdb/master/c/c/k.h
	@test -f c.o || curl -sLO https://github.com/KxSystems/kdb/raw/master/l64/c.o

fh_uds_tq: src/fh_uds_tq.cpp k.h c.o
	$(CXX) $(CXXFLAGS) src/fh_uds_tq.cpp c.o $(LDFLAGS) -o fh_uds_tq

clean:
	rm -f fh_uds_tq k.h c.o
