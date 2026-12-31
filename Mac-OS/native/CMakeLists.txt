
cmake_minimum_required(VERSION 3.13)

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
    set_target_properties(${launcher_target} PROPERTIES
      BUILD_RPATH "@executable_path/cores/umbrella;@executable_path/../Resources/cores/umbrella"
      INSTALL_RPATH "@executable_path/cores/umbrella;@executable_path/../Resources/cores/umbrella")
  elseif(UNIX)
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

if(UMBRELLA_CORE_LIBRARY_FILE)
  if(NOT EXISTS "${UMBRELLA_CORE_LIBRARY_FILE}")
    message(FATAL_ERROR
      "UMBRELLA_CORE_LIBRARY_FILE does not exist: ${UMBRELLA_CORE_LIBRARY_FILE}")
  endif()
  install(FILES "${UMBRELLA_CORE_LIBRARY_FILE}"
    DESTINATION "${UMBRELLA_LAUNCHER_INSTALL_DIR}/cores/umbrella"
    COMPONENT Runtime)
endif()
