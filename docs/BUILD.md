# 编译说明

本模块是 **out-of-tree** 编译的：不改内核树，只把 `kernel/` 当作外部模块目录传给内核。

## 1. 前置条件

| 需要 | 说明 |
| --- | --- |
| 内核源码树 | 必须是与设备**完全一致**的那份（含 vendor/oplus 部分，并已 `olddefconfig` 生成 `.config` 与 `include/generated/`） |
| 交叉工具链 | `clang` + `ld.lld` + LLVM binutils，目标 `aarch64-linux-gnu` |
| `.config` | 需含 `CONFIG_KSU=m`（`obj-$(CONFIG_KSU)` 才会生成 `kernelsu.ko`） |

真我 GT 大师版（RMX3361）的官方源码：

- `https://github.com/realme-kernel-opensource/android_kernel_realme_sm7325`（分支 `realme/sm7325_t_13.1`）
- `https://github.com/realme-kernel-opensource/android_kernel_modules_and_devicetree_realme_sm7325`

> 官方 GPL 包里 `kernel/sched_assist` 等位置是「符号链接被压成文本文件」，需要按内容里写的
> 相对路径 `ln -s` 重建；`net/oplus_modules/` 缺 `Kconfig`/`Makefile`，补空文件即可。

## 2. 编译

```bash
make -C /path/to/kernel/msm-5.4 \
     ARCH=arm64 CC=clang LD=ld.lld AR=llvm-ar NM=llvm-nm \
     OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip \
     CROSS_COMPILE=aarch64-linux-gnu- CLANG_TRIPLE=aarch64-linux-gnu- \
     M=/path/to/this/kernel modules -j4
```

产物：`/path/to/this/kernel/kernelsu.ko`

## 3. 校验（必做）

```bash
# 1) vermagic 必须与设备一字不差
strings kernelsu.ko | grep '^vermagic='
# 期望：vermagic=5.4.254-qgki-gbc9e50096f48 SMP preempt mod_unload modversions aarch64

# 2) 所有未定义符号都必须在这颗内核的导出表里
llvm-nm -u kernelsu.ko | awk '{print $2}' | sort > undef.txt
# 拿到设备上（root）：
#   grep ' __ksymtab_' /proc/kallsyms | sed 's/.*__ksymtab_//' > /data/local/tmp/exp.txt
#   逐个比对，缺一个都 insmod 不进去
```

`prebuilt/kernelsu_undef.txt` 是本机实测通过的清单（158 个）。

## 4. 常见编译错误

| 错误 | 原因 / 处理 |
| --- | --- |
| `unknown argument: '-enable-trivial-auto-var-init-zero-knowing-it-will-be-removed-from-clang'` | 内核树是按旧 clang 配置的，用新 clang 编时把该参数从 `KBUILD_CFLAGS` 里去掉（或包一层 wrapper 过滤） |
| `'linux/pgtable.h' file not found` | 5.8 才有的头，已由 `kernel/include/linux/pgtable.h` 兼容层提供 |
| `implicit declaration of 'copy_from_user_nofault'` | 同上，已由 `kernel/include/ksu_compat54.h` 提供 |
| `no member named 'filter_count' in 'struct seccomp'` | 5.9 才有，已加版本守卫 |
| `invalid application of sizeof to incomplete type 'struct filename_trans_key'` | 5.5 的 SELinux policydb 拆分，`sepolicy.c`/`rules.c`/`selinux_hide.c` 在 <5.5 已是空实现 |

## 5. 为什么是 kprobe

详细原因见根目录 `README.md` 第 2 节。一句话：

> 这颗内核把 `kallsyms_lookup_name`、`init_mm`、`__set_fixmap`、`__flush_dcache_area`
> 等 22 个符号的导出删了，`path_mount`/`path_umount`/`seccomp_filter_release` 干脆不存在，
> 所以既改不了 `sys_call_table` 也改不了 `security_hook_heads`；
> 只有导出的 `register_kprobe()` 还能用，而它内部自带符号解析。
