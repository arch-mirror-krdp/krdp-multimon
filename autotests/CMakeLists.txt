# SPDX-FileCopyrightText: 2026 Nicolas Fella <nicolas.fella@gmx.de>
# SPDX-License-Identifier: BSD-2-Clause

add_test(NAME kcm_smoketest COMMAND kcmshell6 --smoke-test kcm_krdpserver)
set_tests_properties(kcm_smoketest PROPERTIES
    ENVIRONMENT_MODIFICATION QT_PLUGIN_PATH=path_list_prepend:${CMAKE_BINARY_DIR}/bin
)

find_package(Qt6 ${QT_MIN_VERSION} CONFIG REQUIRED Test)
ecm_add_test(monitorlayouttest.cpp TEST_NAME monitorlayouttest LINK_LIBRARIES Qt6::Core Qt6::Gui Qt6::Test)
target_include_directories(monitorlayouttest PRIVATE ${CMAKE_SOURCE_DIR}/src)
