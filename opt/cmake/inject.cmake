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

# PATCH(acar 26-3): cuFFTDx 的 BlockDim 后门宏 —— **只在 26-3 基线上需要**，且带风险，写清楚。
#   为什么必须加：26-3 的 prach_receiver.cu 把 `cufftdx::BlockDim<EPT,FPB>()` 直接拼进 FFT
#   description，并对 800/860/870/890/900/1000/1200/1210 **全部 8 个 arch** 实例化；而 cuFFTDx
#   从头文件里写死
#       #define CUFFTDX_BLOCK_DIM_UNSUPPORTED ((nvcc 版本号) <= 130180)   // 1.6.0 与 1.7.3 完全相同
#       #if CUFFTDX_BLOCK_DIM_UNSUPPORTED && !defined(CUFFTDX_IGNORE_BLOCK_DIM_UNSUPPORTED)
#           static_assert(...)  // "BlockDim operator is not officially supported ..."
#   ⇒ 只要 nvcc ≤ 13.1.80 就必然触发。本机可选工具链只有 12.6 / 12.8 / 13.0，**全都 ≤ 13.1**，
#   也就是说"换 CUDA 13"躲不掉这一刀（12-23 实测：13.0 一样触发）。
#   为什么不用 cuFFTDx 1.7.3 绕：它另有**硬**门槛 `static_assert(CUDART_VERSION >= 13000)`，
#   且该断言不在任何 IGNORE 开关的保护里 ⇒ CUDA 12.8 下无解（头里那句 NVRTC 的判定才有
#   CUFFTDX_IGNORE_DEPRECATED_COMPILER 保护，别被它误导）。
#   为什么不用旧的 1.5.0：它的开关是 `CUFFTDX_DETAIL_TEST_ENABLE_BLOCKDIM`，带 DETAIL_TEST 前缀
#   = cuFFTDx 自己的测试专用，1.5.0 里这特性**真没实现**，不是"没官方支持"。
# ⇒ 结论：1.6.0 + 这个宏是当前工具链下唯一能编的组合，代价是"NV 未对该 nvcc 官方支持 BlockDim"。
#   ⚠ 风险不是零：这属于用了库里未官方支持的代码路径，**必须由板上位级 golden 兜住**
#     （CMCC 口径含 PRACH 样本，正好覆盖这条 FFT 融合路径）；golden 不过就先回到 26-2 交付档。
#   本宏只对 include 了 cufftdx 的 TU 有意义（全仓 grep 无同名宏），不改其它文件的代码生成。
add_compile_definitions(CUFFTDX_IGNORE_BLOCK_DIM_UNSUPPORTED)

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

# ---- 26-3 新增依赖层：header-only 库的搜索路径（无 root 前缀树适配）------------------
# 26-3 新加了 cmake/Dependencies.cmake，它把三个 header-only 库写死成容器里的绝对路径：
#     _sdk_alias_header_only("/usr/local/include/wise_enum" wise_enum::wise_enum)
#     _sdk_alias_header_only("/usr/local/include"           NamedType::NamedType)
# 容器镜像里这些头确实装在 /usr/local，所以那行"顺带"能过；我们这台是**无 root 前缀树**
# （$HOME/acar-prefix），generate 阶段直接报错：
#     Imported target "wise_enum::wise_enum" includes non-existent path
#         "/usr/local/include/wise_enum"
#   —— 涉及 cuphydriver/tests、cuphyl2adapter/lib/nvPHY(+/tests)，26-2 根本没有这三个目录。
# 上游那段自己写的是 `if(NOT TARGET ${target_alias})` ⇒ 只要我们在它之前把 target 定义好，
# 它就不会再建那条死路径。真实 include 形态是 <wise_enum/wise_enum.h>，
# 所以搜索路径要给的**是父目录**（$PREFIX/include），不是 .../wise_enum。
# 只在头文件真的存在时才定义；不存在就留给上游那条路（宁可让它报原始错误，也不要静默少 include 路径）。
if(NOT DEFINED ACAR_HDR_PREFIX OR ACAR_HDR_PREFIX STREQUAL "")
    set(ACAR_HDR_PREFIX "$ENV{HOME}/acar-prefix")
endif()
if(NOT TARGET wise_enum::wise_enum AND EXISTS "${ACAR_HDR_PREFIX}/include/wise_enum/wise_enum.h")
    message(STATUS "inject(acar): wise_enum::wise_enum -> ${ACAR_HDR_PREFIX}/include")
    add_library(wise_enum::wise_enum INTERFACE IMPORTED GLOBAL)
    set_target_properties(wise_enum::wise_enum PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES "${ACAR_HDR_PREFIX}/include")
endif()

# 26-3 第 2 个写死容器路径的 header-only 库：NamedType（cuphy ml_chest / nvPHY 的 strong typedef）。
# 上游 Dependencies.cmake 同样写死 /usr/local/include，且**没有兜底**（不像 phmap 会 FetchContent），
# 缺头时的表现极难看懂：`fluent::NamedType` 解析失败 ⇒ `using SampleCount = fluent::NamedType<...>`
# 整行作废 ⇒ 下游报一片 "MlBasedAdmission has no member named 'samples'" 之类的**假错误**
# （其实只是那条 using 没成立）。真实 include 形态 <NamedType/named_type.hpp> ⇒ 搜索路径给父目录。
# 版本必须钉在仓库自己声明的 commit：cuPHY-CP/.../nv_cell_id_types.hpp:46 注明
#   "joboccara/NamedType@76668abe"（sizeof/trivially_copyable 的静态断言依赖它的实现）。
if(NOT TARGET NamedType::NamedType AND EXISTS "${ACAR_HDR_PREFIX}/include/NamedType/named_type.hpp")
    message(STATUS "inject(acar): NamedType::NamedType -> ${ACAR_HDR_PREFIX}/include")
    add_library(NamedType::NamedType INTERFACE IMPORTED GLOBAL)
    set_target_properties(NamedType::NamedType PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES "${ACAR_HDR_PREFIX}/include")
endif()

# [26-3] phmap（parallel-hashmap）：Dependencies.cmake 的次序是
#   `if(NOT TARGET phmap::phmap)` → 否则看 `/usr/local/include/parallel_hashmap/phmap.h`(无 root 时必不存在)
#   → 否则 **FetchContent 现场 git clone GitHub v2.0.0**。前面两条例外我们都用不上，
#   所以在这里把 target 先定义好，效果等价且有两个实在好处：
#     1) configure 不再需要外网（离线机器/CI 沙箱上"clone 下来 configure 就挂"就是这么来的）；
#     2) 少一个每次全新建树都要重编的 ExternalProject。
#   版本仍钉 v2.0.0（与上游 GIT_TAG 同）；头文件由 opt/scripts/get_26r3_deps.sh 装到前缀树。
if(NOT TARGET phmap::phmap AND EXISTS "${ACAR_HDR_PREFIX}/include/parallel_hashmap/phmap.h")
    message(STATUS "inject(acar): phmap::phmap -> ${ACAR_HDR_PREFIX}/include（离线，不走 FetchContent）")
    add_library(phmap::phmap INTERFACE IMPORTED GLOBAL)
    set_target_properties(phmap::phmap PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES "${ACAR_HDR_PREFIX}/include")
endif()

# [26-3] GCC 12.3 在 srs_chEst.cu:4729 报 -Werror=stringop-overflow 假阳性
#   （"writing 1 byte into a region of size 0"，实际是 12 字节数组 + 运行期变址，越界条件为假）。
#   上游自己在同一处已经用 -Wno-stringop-overread 抑制了同族假阳性，只是 26-3 新增代码踩到了兄弟项；
#   它的容器里是更新的 gcc，不触发。这里只把**这一条**从 error 降回 warning（不是 -Wno- 关掉，
#   仍会打印），不动上游源码，也不改任何代码生成。
#   已实测：GCC 的 -Wno-error=<具体警告> **无论排在裸 -Werror 前还是后都压得住**
#   （gcc 12.3 两个顺序都只出 warning），所以放在 inject 这层（比上游 -Werror 更早）是安全的。
add_compile_options($<$<COMPILE_LANGUAGE:CXX>:-Wno-error=stringop-overflow>)
add_compile_options($<$<COMPILE_LANGUAGE:C>:-Wno-error=stringop-overflow>)
add_compile_options($<$<COMPILE_LANGUAGE:CUDA>:-Xcompiler=-Wno-error=stringop-overflow>)
