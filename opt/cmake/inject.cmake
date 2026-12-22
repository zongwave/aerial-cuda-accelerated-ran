# =============================================================================
# opt/cmake/inject.cmake —— 经 CMAKE_PROJECT_INCLUDE 注入到每个 project() 的公共配方
#
# 为什么这份文件必须进仓库：它不是"环境"，它是**构建配方**——
#   1) 它定义了编译期宏 gsl_CONFIG_DEFAULTS_VERSION=1（aerial 要 gsl-lite v1 默认值）；
#      丢了它 = 换了一套 gsl-lite 语义，源码一样、二进制不一样。
#   2) 它把 fmtlog 以 add_subdirectory 方式做成 fmtlog-shared/-static 目标，
#      cuPHY/nvlog 直接 link 这两个 target；缺了它们 configure 就找不到目标。
#      上游只在 BUILD_NVIPC_ONLY 模式下才建这两个 target，全量构建必须靠这里补。
#   3) 它把一堆 imported target 提升为 GLOBAL，cuPHY-CP 那些兄弟树才看得见。
# 原版一直活在仓库外 ~/acar-prefix/cmake/inject.cmake —— 这正是 12-21~12-22 三次
# "文本没丢、丢的是编译参数"事故的同一个形状，所以 12-22 把它烤进分支（本文件）。
#
# 与仓库外原版的**唯一**差异：fmtlog 源目录不再写死 /home/ft/acar-src/fmtlog-2.0.0，
# 改为读 cache 变量 ACAR_FMTLOG_SRC（configure_repro.sh 用 FMTLOG 变量传进来，
# 缺省 $ENV{HOME}/acar-src/fmtlog-2.0.0）。同一台机器上两者解析结果相同 ⇒ 产物不变。
# 目录不存在时**直接 fatal**，不允许静默退化成"没有 fmtlog target"。
# =============================================================================
if(DEFINED _AERIAL_INJECT_DONE)
    return()
endif()
set(_AERIAL_INJECT_DONE 1)

# PATCH(acar): aerial expects gsl-lite v1 defaults + fmt>=10
add_compile_definitions(gsl_CONFIG_DEFAULTS_VERSION=1)

find_package(gsl-lite       CONFIG QUIET)
find_package(yaml-cpp       CONFIG QUIET)
find_package(CLI11          CONFIG QUIET)
find_package(fmt            CONFIG QUIET)
find_package(Eigen3         CONFIG QUIET)
find_package(nlohmann_json  CONFIG QUIET)
find_package(GTest          CONFIG QUIET)
find_package(benchmark      CONFIG QUIET)

# fmtlog: full build expects fmtlog-shared/-static targets (upstream only adds
# them in BUILD_NVIPC_ONLY mode); the vendored subproject lives outside the repo.
if(NOT TARGET fmtlog-static)
    if(NOT DEFINED ACAR_FMTLOG_SRC OR ACAR_FMTLOG_SRC STREQUAL "")
        set(ACAR_FMTLOG_SRC "$ENV{HOME}/acar-src/fmtlog-2.0.0")
    endif()
    if(NOT EXISTS "${ACAR_FMTLOG_SRC}/CMakeLists.txt")
        message(FATAL_ERROR
          "inject.cmake: 找不到 fmtlog 源目录 '${ACAR_FMTLOG_SRC}'（要它提供 fmtlog-shared/-static）。\n"
          "  取法：下载 fmtlog v2.0.0 解到该目录，或用 FMTLOG=<dir> bash opt/scripts/configure_repro.sh 指过去。\n"
          "  先跑 bash opt/scripts/check_env.sh 看整份环境前置清单。")
    endif()
    message(STATUS "inject(acar): fmtlog from ${ACAR_FMTLOG_SRC}")
    add_subdirectory("${ACAR_FMTLOG_SRC}" ${CMAKE_BINARY_DIR}/_acar_fmtlog)
    set_property(TARGET fmtlog-shared PROPERTY POSITION_INDEPENDENT_CODE ON)
    set_property(TARGET fmtlog-static PROPERTY POSITION_INDEPENDENT_CODE ON)
endif()

foreach(_t gsl::gsl-lite gsl-lite::gsl-lite yaml-cpp::yaml-cpp CLI11::CLI11 fmt::fmt Eigen3::Eigen
           nlohmann_json::nlohmann_json benchmark::benchmark GTest::gtest GTest::gtest_main)
    if(TARGET ${_t})
        set_property(TARGET ${_t} PROPERTY IMPORTED_GLOBAL TRUE)
    endif()
endforeach()
