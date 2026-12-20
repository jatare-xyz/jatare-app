cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES C CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Фирменная иконка приложения: компилируем в GResource и ставим как иконку окна
# по умолчанию (см. my_application.cc). Растр генерируется tools/build-icons.sh.
set(JATARE_ICON "${CMAKE_CURRENT_SOURCE_DIR}/resources/app_icon.png")
if(EXISTS "${JATARE_ICON}")
  find_program(GLIB_COMPILE_RESOURCES glib-compile-resources REQUIRED)
  set(JATARE_GRESOURCE_C "${CMAKE_CURRENT_BINARY_DIR}/jatare_app_resources.c")
  add_custom_command(
    OUTPUT "${JATARE_GRESOURCE_C}"
    COMMAND "${GLIB_COMPILE_RESOURCES}"
      "--sourcedir=${CMAKE_CURRENT_SOURCE_DIR}/resources"
      "--target=${JATARE_GRESOURCE_C}"
      "--generate-source"
      "${CMAKE_CURRENT_SOURCE_DIR}/resources/jatare_app.gresource.xml"
    DEPENDS "${JATARE_ICON}"
      "${CMAKE_CURRENT_SOURCE_DIR}/resources/jatare_app.gresource.xml"
    VERBATIM
  )
  target_sources(${BINARY_NAME} PRIVATE "${JATARE_GRESOURCE_C}")
  target_compile_definitions(${BINARY_NAME} PRIVATE JATARE_HAS_ICON)
endif()
