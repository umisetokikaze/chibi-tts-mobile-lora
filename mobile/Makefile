CXXFLAGS ?= -O3 -std=c++17 -Wall -Wextra -Wpedantic
SRC = main.cpp adapter.cpp features.cpp fit.cpp forward.cpp train.cpp vocoder.cpp
HEADERS = $(wildcard *.h)
NDK_BIN = $(ANDROID_NDK_HOME)/toolchains/llvm/prebuilt/linux-x86_64/bin
ANDROID = $(NDK_BIN)/aarch64-linux-android26-clang++

chibi-lora: $(SRC) $(HEADERS)
	$(CXX) $(CXXFLAGS) $(SRC) -o $@

chibi-lora-android: $(SRC) $(HEADERS)
	$(ANDROID) $(CXXFLAGS) -static-libstdc++ -Wl,-z,max-page-size=16384 $(SRC) -o $@
	$(NDK_BIN)/llvm-strip $@

check-features: features.cpp test_features.cpp audio_features.h
	$(CXX) $(CXXFLAGS) features.cpp test_features.cpp -o $@
	./$@

chibi-lora-static: $(SRC) $(HEADERS)
	$(ANDROID) $(CXXFLAGS) -static -fno-emulated-tls -DCHIBI_STATIC -Wl,-z,max-page-size=16384 $(SRC) -o $@
	$(NDK_BIN)/llvm-strip $@
