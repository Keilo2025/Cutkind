# SPDX-License-Identifier: GPL-3.0-or-later
cmake_minimum_required(VERSION 3.24)

# Xcode can default to an SDK newer than the Mac running the editor.
# Set the minimum before project() so the compiler and Info.plist agree.
if(CMAKE_GENERATOR STREQUAL "Xcode" AND NOT CMAKE_OSX_DEPLOYMENT_TARGET)
    set(macos_target "$ENV{MACOSX_DEPLOYMENT_TARGET}")
    if(NOT macos_target)
        execute_process(COMMAND /usr/bin/sw_vers -productVersion
            OUTPUT_VARIABLE macos_version COMMAND_ERROR_IS_FATAL ANY)
        string(REGEX MATCH "^[0-9]+[.][0-9]+" macos_target "${macos_version}")
    endif()
    set(CMAKE_OSX_DEPLOYMENT_TARGET "${macos_target}" CACHE STRING "Minimum macOS version" FORCE)
endif()

project(Cutkind VERSION 0.1.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MLT REQUIRED IMPORTED_TARGET mlt++-7)

add_library(cutkind-engine src/project.cpp src/mixer.cpp src/graphics.cpp src/engine.cpp src/captions.cpp
    src/rhythm.cpp src/effects.cpp src/grade.cpp src/visualeffects.cpp src/transitions.cpp src/effectservices.cpp)
target_link_libraries(cutkind-engine PUBLIC Qt6::Widgets PkgConfig::MLT)
target_include_directories(cutkind-engine PUBLIC src)

include(CTest)
if(BUILD_TESTING)
    add_test(NAME help-coverage COMMAND python3 "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check-help.py")
    add_executable(cutkind-graphics-proof tests/graphics.cpp)
    target_link_libraries(cutkind-graphics-proof PRIVATE cutkind-engine)
    add_test(NAME graphics-proof COMMAND cutkind-graphics-proof)
    set_tests_properties(graphics-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 60)
    add_executable(cutkind-rhythm-proof tests/rhythm.cpp)
    target_link_libraries(cutkind-rhythm-proof PRIVATE cutkind-engine)
    add_test(NAME rhythm-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/rhythm.sh"
        $<TARGET_FILE:cutkind-rhythm-proof> "${CMAKE_CURRENT_BINARY_DIR}/rhythm-proof")
    set_tests_properties(rhythm-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 90)
    add_executable(cutkind-mixer-proof tests/mixer.cpp)
    target_link_libraries(cutkind-mixer-proof PRIVATE cutkind-engine)
    add_test(NAME mixer-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/mixer.sh"
        $<TARGET_FILE:cutkind-mixer-proof> "${CMAKE_CURRENT_BINARY_DIR}/mixer-proof"
        "${CMAKE_CURRENT_SOURCE_DIR}/shared/fixtures/mixer.json")
    set_tests_properties(mixer-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 60)
    add_executable(cutkind-grade-proof tests/grade.cpp)
    target_link_libraries(cutkind-grade-proof PRIVATE cutkind-engine)
    add_test(NAME grade-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/grade.sh"
        $<TARGET_FILE:cutkind-grade-proof> "${CMAKE_CURRENT_BINARY_DIR}/grade-proof")
    set_tests_properties(grade-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 90)
    add_executable(cutkind-effects-proof tests/effects.cpp)
    target_link_libraries(cutkind-effects-proof PRIVATE cutkind-engine)
    add_test(NAME effects-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/effects.sh"
        $<TARGET_FILE:cutkind-effects-proof> "${CMAKE_CURRENT_BINARY_DIR}/effects-proof")
    set_tests_properties(effects-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 60)
    add_executable(cutkind-captions-proof tests/captions.cpp)
    target_link_libraries(cutkind-captions-proof PRIVATE cutkind-engine)
    add_test(NAME captions-proof COMMAND cutkind-captions-proof)
    set_tests_properties(captions-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 60)
    add_executable(cutkind-proof tests/proof.cpp)
    target_link_libraries(cutkind-proof PRIVATE cutkind-engine)
    add_test(NAME engine-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/proof.sh"
        $<TARGET_FILE:cutkind-proof> "${CMAKE_CURRENT_BINARY_DIR}/proof")
    set_tests_properties(engine-proof PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 45)
endif()

option(CUTKIND_BUILD_UI "Build the Cutkind desktop editor" ON)
if(CUTKIND_BUILD_UI)
    find_package(Qt6 6.5 REQUIRED COMPONENTS Quick QuickControls2)
    qt_add_executable(Cutkind MACOSX_BUNDLE src/main.cpp src/editor.cpp src/editor_rhythm.cpp src/editor_captions.cpp src/editor.h)
    target_link_libraries(Cutkind PRIVATE cutkind-engine Qt6::Quick Qt6::QuickControls2)
    qt_add_resources(Cutkind "editor-ui" PREFIX "/cutkind" BASE qml
        FILES qml/Main.qml qml/TimingDialog.qml qml/AdjustmentDialog.qml qml/MixerDialog.qml qml/GraphicsDialog.qml qml/SafeGuides.qml qml/EditorMenuBar.qml qml/CutButton.qml qml/Timeline.qml qml/CaptionPanel.qml qml/CaptionFormatDialog.qml qml/ClipEffects.qml
              qml/EffectBrowser.qml qml/EffectStack.qml qml/ToolIcon.qml qml/ExportOptions.qml qml/ExportShareBar.qml
              qml/AboutDialog.qml qml/CutkindMark.qml qml/GradeDialog.qml qml/CutComboBox.qml
              qml/CutMenu.qml qml/CutMenuItem.qml qml/HelpGuide.qml)
    file(GLOB guide_images CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/shared/help/mac/*.png")
    qt_add_resources(Cutkind "help-text" PREFIX "/cutkind/help" BASE shared/help/content
        FILES shared/help/content/guide.json)
    qt_add_resources(Cutkind "help-images" PREFIX "/cutkind/help" BASE shared/help/mac
        FILES ${guide_images})
    qt_add_resources(Cutkind "transition-samples" PREFIX "/cutkind" BASE assets
        FILES assets/transitions/lake.png assets/transitions/balloon.png)
    if(BUILD_TESTING)
        find_package(Qt6 REQUIRED COMPONENTS Test)
        target_sources(Cutkind PRIVATE tests/ui.cpp)
        target_link_libraries(Cutkind PRIVATE Qt6::Test)
        target_compile_definitions(Cutkind PRIVATE CUTKIND_UI_TEST=1)
        add_test(NAME rhythm-ui COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/rhythm-ui.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/rhythm-ui")
        set_tests_properties(rhythm-ui PROPERTIES TIMEOUT 90
            ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;SDL_AUDIODRIVER=dummy")
        add_test(NAME graphics-ui COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/graphics-ui.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/graphics-ui")
        set_tests_properties(graphics-ui PROPERTIES TIMEOUT 60
            ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;SDL_AUDIODRIVER=dummy")
        add_test(NAME desktop-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/ui-proof.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/desktop-proof")
        add_test(NAME export-proof COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/export-proof.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/export-proof")
        add_test(NAME transport-shortcuts COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/ui-proof.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/transport-shortcuts" --transport-shortcuts)
        add_test(NAME edit-shortcuts COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/ui-proof.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/edit-shortcuts" --edit-shortcuts)
        add_test(NAME menu-bar COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/ui-proof.sh"
            $<TARGET_FILE:Cutkind> "${CMAKE_CURRENT_BINARY_DIR}/menu-bar" --menu-bar)
        set_tests_properties(desktop-proof export-proof PROPERTIES TIMEOUT 90)
        set_tests_properties(transport-shortcuts edit-shortcuts menu-bar PROPERTIES TIMEOUT 20)
        set_tests_properties(desktop-proof export-proof transport-shortcuts edit-shortcuts menu-bar PROPERTIES
            ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;SDL_AUDIODRIVER=dummy")
    endif()
    if(APPLE)
        target_sources(Cutkind PRIVATE assets/Cutkind.icns)
        set_source_files_properties(assets/Cutkind.icns PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
        # Only include the optional local transcription tools after setup.
        option(CUTKIND_BUNDLE_WHISPER "Include the locally prepared Whisper CLI and English model" ON)
        set(whisper_cli "${CMAKE_CURRENT_SOURCE_DIR}/.deps/whisper-build/bin/whisper-cli")
        set(whisper_model "${CMAKE_CURRENT_SOURCE_DIR}/.deps/whisper-models/ggml-base.en-q5_1.bin")
        set(whisper_src "${CMAKE_CURRENT_SOURCE_DIR}/.deps/whisper-src")
        if(CUTKIND_BUNDLE_WHISPER AND EXISTS "${whisper_cli}" AND EXISTS "${whisper_model}")
            target_sources(Cutkind PRIVATE "${whisper_cli}" "${whisper_model}" "${whisper_src}/LICENSE")
            set_source_files_properties("${whisper_cli}" PROPERTIES MACOSX_PACKAGE_LOCATION Helpers)
            set_source_files_properties("${whisper_model}" "${whisper_src}/LICENSE"
                PROPERTIES MACOSX_PACKAGE_LOCATION Resources/whisper)
            if(BUILD_TESTING AND EXISTS "${whisper_src}/samples/jfk.wav")
                add_test(NAME captions-bundled COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/captions-ui.sh"
                    $<TARGET_FILE:Cutkind> "${whisper_src}/samples/jfk.wav" "${CMAKE_CURRENT_BINARY_DIR}/captions-bundled")
                set_tests_properties(captions-bundled PROPERTIES TIMEOUT 300 ENVIRONMENT
                    "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;SDL_AUDIODRIVER=dummy;CUTKIND_WHISPER_CLI=;CUTKIND_WHISPER_MODEL=")
            endif()
        endif()
        set_target_properties(Cutkind PROPERTIES
            MACOSX_BUNDLE_ICON_FILE Cutkind.icns
            MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/assets/Info.plist.in")
    endif()
    set_target_properties(Cutkind PROPERTIES
        MACOSX_BUNDLE_BUNDLE_NAME Cutkind
        MACOSX_BUNDLE_GUI_IDENTIFIER org.cutkind.editor
        MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
        MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}")
endif()
