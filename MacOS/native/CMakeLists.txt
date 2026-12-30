# Umbrella POSIX core launchers: UmbrellaCli / UmbrellaCoreEngine /
# UmbrellaAdmin, all built from umbrella_launcher_posix.c (see that file).
#
# Two ways this is used:
#   1. Linux: linux/CMakeLists.txt add_subdirectory()s this folder, so the
#      launchers are built and installed into the Flutter bundle root, next
#      to the UmbrellaVPN binary, where the Dart side looks for them
#      (appDir first, then appDir/cores/...).
#   2. macOS / standalone: configure this folder directly and install into
#      the .app bundle, e.g.
#        cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Release \
#              -DCMAKE_INSTALL_PREFIX=build/.../UmbrellaVPN.app/Contents/MacOS
#        cmake --build build/native && cmake --install build/native
#      packaging/package-macos.sh does exactly that.
#
# The core library itself (cores/umbrella/libUmbrellaCore.so|.dylib) is NOT
# built here and is not in git; packaging copies it in from the official
# core package. On Linux, pass -DUMBRELLA_CORE_LIBRARY_FILE=/path/to/
# libUmbrellaCore.so to have CMake install it into cores/umbrella/ too.

cmake_minimum_required(VERSION 3.13)

# Only declare a project when configured standalone; when the Flutter Linux
# runner includes us, its project() already ran.
if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  project(umbrella_native_posix LANGUAGES C)
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Release" CACHE STRING "Build type" FORCE)
  endif()
endif()

if(NOT DEFINED UMBRELLA_LAUNCHER_INSTALL_DIR)
  set(UMBRELLA_LAUNCHER_INSTALL_DIR ".")
endif()

find_package(Threads REQUIRED)

foreach(launcher UmbrellaCli UmbrellaCoreEngine UmbrellaAdmin)
  string(TOLOWER "${launcher}" launcher_target)
  add_executable(${launcher_target}
    "${CMAKE_CURRENT_SOURCE_DIR}/umbrella_launcher_posix.c")
  set_target_properties(${launcher_target} PROPERTIES
    OUTPUT_NAME "${launcher}"
    C_STANDARD 11
    C_STANDARD_REQUIRED ON)
  target_compile_options(${launcher_target} PRIVATE -Wall -Wextra)
  target_link_libraries(${launcher_target} PRIVATE
    ${CMAKE_DL_LIBS} Threads::Threads)
  if(APPLE)
    # Core staged in Contents/MacOS/cores/umbrella (next to the launcher)
    # or Contents/Resources/cores/umbrella; make the core's own bundled
    # dependencies (e.g. libcronet.dylib) findable from both.
    set_target_properties(${launcher_target} PROPERTIES
      BUILD_RPATH "@executable_path/cores/umbrella;@executable_path/../Resources/cores/umbrella"
      INSTALL_RPATH "@executable_path/cores/umbrella;@executable_path/../Resources/cores/umbrella")
  elseif(UNIX)
    # DT_RPATH (not RUNPATH, hence --disable-new-dtags) so the search path
    # also applies to dependencies of the dlopen()ed core library.
    set_target_properties(${launcher_target} PROPERTIES
      BUILD_RPATH "$ORIGIN/cores/umbrella:$ORIGIN/lib"
      INSTALL_RPATH "$ORIGIN/cores/umbrella:$ORIGIN/lib")
    target_link_options(${launcher_target} PRIVATE
      "LINKER:--disable-new-dtags")
  endif()
  install(TARGETS ${launcher_target}
    RUNTIME DESTINATION "${UMBRELLA_LAUNCHER_INSTALL_DIR}"
    COMPONENT Runtime)
endforeach()

# Optional: stage the official core library into cores/umbrella/ next to
# the launchers. Packaging scripts normally do this copy themselves so the
# checksum from assets/cores/manifest.json can be verified first.
if(UMBRELLA_CORE_LIBRARY_FILE)
  if(NOT EXISTS "${UMBRELLA_CORE_LIBRARY_FILE}")
    message(FATAL_ERROR
      "UMBRELLA_CORE_LIBRARY_FILE does not exist: ${UMBRELLA_CORE_LIBRARY_FILE}")
  endif()
  install(FILES "${UMBRELLA_CORE_LIBRARY_FILE}"
    DESTINATION "${UMBRELLA_LAUNCHER_INSTALL_DIR}/cores/umbrella"
    COMPONENT Runtime)
endif()
