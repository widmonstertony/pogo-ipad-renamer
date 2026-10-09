ARCHS = arm64
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
THEOS_PLATFORM_DEB_COMPRESSION_TYPE = gzip
INSTALL_TARGET_PROCESSES = PokemonGOOrganizer

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = PokemonGOOrganizer
PokemonGOOrganizer_FILES = OrganizerApp.swift OrganizerModel.swift ContentView.swift
PokemonGOOrganizer_FRAMEWORKS = SwiftUI UIKit Foundation
PokemonGOOrganizer_SWIFTFLAGS = -O

TOOL_NAME = pogo-organizerd pogo-ax-recover pogo-memory-budget
pogo-organizerd_FILES = daemon/main.m daemon/PGOMCPClient.m daemon/PGOVisionReader.m daemon/PGOStateStore.m daemon/PGONickname.m daemon/PGOIVDecoder.m daemon/PGODetailIdentity.m daemon/PGOFieldVerifier.m daemon/PGOBatchEngine.m daemon/PGOScreenPolicy.m
pogo-organizerd_CFLAGS = -fobjc-arc -O2 -Wall -Wextra
pogo-organizerd_FRAMEWORKS = Foundation UIKit Vision CoreGraphics ImageIO
pogo-organizerd_INSTALL_PATH = /usr/libexec
pogo-ax-recover_FILES = daemon/pogo_ax_recover.c
pogo-ax-recover_CFLAGS = -O2 -Wall -Wextra
pogo-ax-recover_INSTALL_PATH = /usr/libexec
pogo-memory-budget_FILES = daemon/pogo_memory_budget.c
pogo-memory-budget_CFLAGS = -O2 -Wall -Wextra
pogo-memory-budget_LIBRARIES = proc
pogo-memory-budget_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/application.mk
include $(THEOS_MAKE_PATH)/tool.mk

after-stage::
	$(ECHO_NOTHING)chmod 0755 $(THEOS_STAGING_DIR)/usr/libexec/pogo-organizerd$(ECHO_END)
	$(ECHO_NOTHING)chmod 0755 $(THEOS_STAGING_DIR)/usr/libexec/pogo-ax-recover$(ECHO_END)
	$(ECHO_NOTHING)chmod 0755 $(THEOS_STAGING_DIR)/usr/libexec/pogo-memory-budget$(ECHO_END)
