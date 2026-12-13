.PHONY: app run-app clean-app dist publish

APP_DIR := macos
APP_PROJECT := $(APP_DIR)/K9.xcodeproj
APP_BUILD_DIR := $(APP_DIR)/build
APP_DERIVED_DATA := $(APP_BUILD_DIR)/DerivedData
APP_BUNDLE := $(APP_BUILD_DIR)/K9.app

app:
	cd $(APP_DIR) && xcodegen generate
	xcodebuild -project $(APP_PROJECT) -scheme K9 -configuration Debug -derivedDataPath $(APP_DERIVED_DATA) CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY="-" build
	rm -rf $(APP_BUNDLE)
	mkdir -p $(APP_BUILD_DIR)
	cp -R $(APP_DERIVED_DATA)/Build/Products/Debug/K9.app $(APP_BUNDLE)

run-app:
	@if [ ! -d "$(APP_BUNDLE)" ]; then $(MAKE) app; fi
	open "$(APP_BUNDLE)"

clean-app:
	rm -rf $(APP_BUILD_DIR) $(APP_PROJECT)

dist:
	$(if $(VERSION),VERSION='$(VERSION)' )$(if $(NOTARIZE),NOTARIZE='$(NOTARIZE)' )scripts/dist.sh

publish:
	$(if $(VERSION),VERSION='$(VERSION)' )$(if $(DRY_RUN),DRY_RUN='$(DRY_RUN)' )$(if $(YES),YES='$(YES)' )scripts/publish.sh
