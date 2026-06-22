# Desolarium — Makefile

ifeq (,$(filter help,$(MAKECMDGOALS)))
  CC      := $(shell xcrun -find clang)
  SDKROOT ?= $(shell xcrun --show-sdk-path)
else
  CC      := clang
  SDKROOT :=
endif

PROJECT     = Desolarium
DYLIB_NAME  = lib$(PROJECT).dylib

BUILD_DIR   = build
SRC_DIR     = src
INSTALL_DIR = /var/ammonia/core/tweaks

ARCHS = -arch x86_64 -arch arm64 -arch arm64e

CFLAGS = -Wall -Wextra -O2 -fobjc-arc -isysroot $(SDKROOT) -I$(SRC_DIR)
FRAMEWORKS = -framework Foundation

DYLIB_SOURCES = $(SRC_DIR)/Desolarium.m

DYLIB_FLAGS = -dynamiclib -install_name @rpath/$(DYLIB_NAME) \
              -compatibility_version 1.0.0 -current_version 1.0.0

WHITELIST_SRC  = $(DYLIB_NAME).whitelist
BLACKLIST_SRC  = $(DYLIB_NAME).blacklist

.PHONY: all clean install uninstall help

all: clean $(BUILD_DIR)/$(DYLIB_NAME) ## Build the dylib

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/$(DYLIB_NAME): | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(ARCHS) $(DYLIB_FLAGS) $(DYLIB_SOURCES) -o $@ $(FRAMEWORKS)

install: all ## Install dylib + whitelist + blacklist
	sudo mkdir -p $(INSTALL_DIR)
	sudo install -m 755 $(BUILD_DIR)/$(DYLIB_NAME) $(INSTALL_DIR)/
	sudo install -m 644 $(WHITELIST_SRC) $(INSTALL_DIR)/
	@if [ -f $(BLACKLIST_SRC) ]; then sudo install -m 644 $(BLACKLIST_SRC) $(INSTALL_DIR)/; fi
	@echo "Installed. Relaunch a target app to apply (e.g. Finder: killall Finder)."
	@echo "Apps are controlled by $(WHITELIST_SRC) — edit it and relaunch to add more."

uninstall: ## Remove installed files
	sudo rm -f $(INSTALL_DIR)/$(DYLIB_NAME) \
	           $(INSTALL_DIR)/$(WHITELIST_SRC) \
	           $(INSTALL_DIR)/$(BLACKLIST_SRC)
	@echo "Uninstalled $(PROJECT). Relaunch affected apps."

clean: ## Remove build artifacts
	@rm -rf $(BUILD_DIR)

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  %-12s %s\n", $$1, $$2}'
