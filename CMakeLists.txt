# SPDX-License-Identifier: GPL-3.0-or-later
cmake_minimum_required(VERSION 3.24)
project(Cutkind VERSION 0.1.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MLT REQUIRED IMPORTED_TARGET mlt++-7)

add_library(cutkind-engine src/project.cpp src/engine.cpp src/captions.cpp
    src/effects.cpp src/visualeffects.cpp src/transitions.cpp src/effectservices.cpp)
target_link_libraries(cutkind-engine PUBLIC Qt6::Widgets PkgConfig::MLT)
target_include_directories(cutkind-engine PUBLIC src)

include(CTest)
if(BUILD_TESTING)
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
    qt_add_executable(Cutkind MACOSX_BUNDLE src/main.cpp src/editor.cpp src/editor_captions.cpp src/editor.h)
    target_link_libraries(Cutkind PRIVATE cutkind-engine Qt6::Quick Qt6::QuickControls2)
    qt_add_resources(Cutkind "editor-ui" PREFIX "/cutkind" BASE qml
        FILES qml/Main.qml qml/EditorMenuBar.qml qml/CutButton.qml qml/Timeline.qml qml/CaptionPanel.qml qml/ClipEffects.qml
              qml/EffectBrowser.qml qml/EffectStack.qml qml/ToolIcon.qml qml/ExportOptions.qml
              qml/AboutDialog.qml qml/CutkindMark.qml)
    qt_add_resources(Cutkind "transition-samples" PREFIX "/cutkind" BASE assets
        FILES assets/transitions/lake.png assets/transitions/balloon.png)
    if(BUILD_TESTING)
        find_package(Qt6 REQUIRED COMPONENTS Test)
        target_sources(Cutkind PRIVATE tests/ui.cpp)
        target_link_libraries(Cutkind PRIVATE Qt6::Test)
        target_compile_definitions(Cutkind PRIVATE CUTKIND_UI_TEST=1)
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
