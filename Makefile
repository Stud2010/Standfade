ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = standoff2

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = qf
qf_FILES = src/main.mm src/qf_il2cpp.mm src/qf_hook.mm src/qf_game.mm src/qf_ui.mm
qf_FRAMEWORKS = UIKit Foundation
qf_LDFLAGS = -undefined dynamic_lookup
qf_CFLAGS = -fobjc-arc -O2 -std=c++17 -Wno-deprecated-declarations -Wno-unused-function

include $(THEOS_MAKE_PATH)/library.mk
