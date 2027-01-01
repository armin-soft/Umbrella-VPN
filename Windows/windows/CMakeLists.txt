cmake_minimum_required(VERSION 3.25)
project(UmbrellaVPN VERSION "1.1.10" LANGUAGES C CXX)

set(BINARY_NAME "UmbrellaVPN")

cmake_policy(VERSION 3.25...4.5)

get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()

set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

add_definitions(-DUNICODE -D_UNICODE)

function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

add_subdirectory("runner")

enable_language(RC)
set(UMBRELLA_LAUNCHER_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/../native/umbrella_launcher.c")
set(UMBRELLA_LAUNCHER_RC "${CMAKE_CURRENT_SOURCE_DIR}/../native/umbrella_launcher.rc")
set(UMBRELLA_FILE_VERSION "${CMAKE_PROJECT_VERSION_MAJOR},${CMAKE_PROJECT_VERSION_MINOR},${CMAKE_PROJECT_VERSION_PATCH},0")

add_executable(umbrella_cli "${UMBRELLA_LAUNCHER_SOURCE}" "${UMBRELLA_LAUNCHER_RC}")
target_compile_options(umbrella_cli PRIVATE
  $<$<COMPILE_LANGUAGE:C>:/W3> $<$<COMPILE_LANGUAGE:C>:/utf-8>)
target_compile_definitions(umbrella_cli PRIVATE
  UMBRELLA_FILE_VERSION=${UMBRELLA_FILE_VERSION}
  UMBRELLA_FILE_VERSION_TEXT="${PROJECT_VERSION}.0"
  UMBRELLA_FILE_DESCRIPTION="Umbrella CLI"
  UMBRELLA_INTERNAL_NAME="UmbrellaCli.exe")
target_link_options(umbrella_cli PRIVATE /SUBSYSTEM:CONSOLE /MANIFEST:NO)
set_target_properties(umbrella_cli PROPERTIES OUTPUT_NAME "UmbrellaCli" WIN32_EXECUTABLE OFF)

add_executable(umbrella_admin "${UMBRELLA_LAUNCHER_SOURCE}" "${UMBRELLA_LAUNCHER_RC}")
target_compile_options(umbrella_admin PRIVATE
  $<$<COMPILE_LANGUAGE:C>:/W3> $<$<COMPILE_LANGUAGE:C>:/utf-8>)
target_compile_definitions(umbrella_admin PRIVATE
  UMBRELLA_LAUNCHER_GUI
  UMBRELLA_FILE_VERSION=${UMBRELLA_FILE_VERSION}
  UMBRELLA_FILE_VERSION_TEXT="${PROJECT_VERSION}.0"
  UMBRELLA_FILE_DESCRIPTION="Umbrella Administrator"
  UMBRELLA_INTERNAL_NAME="UmbrellaAdmin.exe")
target_link_options(umbrella_admin PRIVATE /SUBSYSTEM:WINDOWS /MANIFEST:NO)
set_target_properties(umbrella_admin PROPERTIES OUTPUT_NAME "UmbrellaAdmin" WIN32_EXECUTABLE ON)

add_executable(umbrella_engine "${UMBRELLA_LAUNCHER_SOURCE}" "${UMBRELLA_LAUNCHER_RC}")
target_compile_options(umbrella_engine PRIVATE
  $<$<COMPILE_LANGUAGE:C>:/W3> $<$<COMPILE_LANGUAGE:C>:/utf-8>)
target_compile_definitions(umbrella_engine PRIVATE
  UMBRELLA_LAUNCHER_GUI
  UMBRELLA_FILE_VERSION=${UMBRELLA_FILE_VERSION}
  UMBRELLA_FILE_VERSION_TEXT="${PROJECT_VERSION}.0"
  UMBRELLA_FILE_DESCRIPTION="Umbrella Core Engine"
  UMBRELLA_INTERNAL_NAME="UmbrellaCoreEngine.exe")
target_link_options(umbrella_engine PRIVATE /SUBSYSTEM:WINDOWS /MANIFEST:NO)
set_target_properties(umbrella_engine PROPERTIES OUTPUT_NAME "UmbrellaCoreEngine" WIN32_EXECUTABLE ON)

set(UMBRELLA_MANIFEST "${CMAKE_CURRENT_BINARY_DIR}/umbrella_admin.manifest.xml")
file(WRITE "${UMBRELLA_MANIFEST}" "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>
<assembly xmlns=\"urn:schemas-microsoft-com:asm.v1\" manifestVersion=\"1.0\">
  <trustInfo xmlns=\"urn:schemas-microsoft-com:asm.v3\">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level=\"requireAdministrator\" uiAccess=\"false\"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
  <compatibility xmlns=\"urn:schemas-microsoft-com:compatibility.v1\">
    <application>
      <supportedOS Id=\"{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}\"/>
    </application>
  </compatibility>
</assembly>
")

get_filename_component(UMBRELLA_COMPILER_DIR "${CMAKE_CXX_COMPILER}" DIRECTORY)
find_program(UMBRELLA_MT NAMES mt.exe
  HINTS "${UMBRELLA_COMPILER_DIR}"
  PATHS "C:/Program Files (x86)/Windows Kits/10/bin"
  PATH_SUFFIXES x64)
if(NOT UMBRELLA_MT)
  file(GLOB UMBRELLA_MT_CANDIDATES
    "C:/Program Files (x86)/Windows Kits/10/bin/*/x64/mt.exe")
  if(UMBRELLA_MT_CANDIDATES)
    list(SORT UMBRELLA_MT_CANDIDATES)
    list(GET UMBRELLA_MT_CANDIDATES -1 UMBRELLA_MT)
  endif()
endif()
if(UMBRELLA_MT)
  add_custom_command(TARGET umbrella_admin POST_BUILD
    COMMAND "${UMBRELLA_MT}" -nologo -manifest "${UMBRELLA_MANIFEST}"
            "-outputresource:$<TARGET_FILE:umbrella_admin>;#1"
    COMMENT "Embedding the Umbrella administrator manifest"
    VERBATIM)
else()
  message(FATAL_ERROR "mt.exe not found: UmbrellaAdmin.exe would not request administrator rights, so the TUN core could never start. Install the Windows SDK.")
endif()

include(flutter/generated_plugins.cmake)

set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} umbrella_cli umbrella_admin umbrella_engine RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
