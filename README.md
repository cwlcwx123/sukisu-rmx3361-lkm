# SukiSU-Ultra LKM for realme RMX3361 (SM7325 / 5.4.254-qgki)

把 [SukiSU-Ultra](https://github.com/SukiSU-Ultra/SukiSU-Ultra)（KernelSU 分支）移植成
**可在运行中的内核里 `insmod` 的 LKM**，用于**未解锁 BootLoader、无法刷机**的
realme RMX3361，借助一次内核提权（ghostlock）拿到**临时 root**，并让 SukiSU 管理器识别内核。

> 重启失效，重跑即复活。不解锁 BL、不刷机、不动任何分区。

---

## 0. 关于第三方评审的回应

有人给这份仓库写过一段很中肯的评审——"高质量的单机移植踩坑记录，但作为可用的 root 方案成熟度很低"。
下面逐条回应：**该承认的直接承认，该澄清的给出依据。**

### 0.1 完全接受的部分

| 评审意见 | 回应 |
| --- | --- |
| 单人单机项目、2 star、换固件即废、维护性≈0 | **属实**。这不是产品，是"某一台机器的一次移植档案"。`vermagic` 精确绑定 `5.4.254-qgki-gbc9e50096f48`，任何一次 OTA 都会让它失效 |
| 稳定性靠"别碰"维持 | **属实**。只有"正常走完"这一条路径被充分验证；`rmmod`、重复跑 exploit、并发加载都会触发 PMIC 看门狗硬复位。容错手段目前只有 `safe=1/2`（分级降级）和 `ksu_boot.log`（落盘进度标记） |
| 实用面窄、过不了 Play Integrity / 银行 | **属实**。Permissive + kprobe 痕迹 + 无隐藏，本质是"用户态可见的 root" |
| 依赖 ghostlock，属灰色地带 | **属实**。没有提权链，这套东西一行都跑不起来 |

### 0.2 需要澄清的部分

**① "能力被大幅阉割" —— 不是实现偷懒，是上游能力在这颗内核上不存在**

- **sepolicy 注入**：上游实现依赖 5.5+ 的 `struct selinux_policy` 拆分；5.4 是旧布局（`filename_trans_key`、`policydb` 结构完全不同），代码根本编译不过
- **LSM 钩子**：`security_add_hooks()` 是 `__init`，late-load 调用必崩；改写 `security_hook_heads` 又需要写 `ro_after_init` 内存，而这颗内核没导出 `init_mm` / `__set_fixmap` / `__flush_dcache_area`

所以"必须常驻 Permissive"不是设计选择，而是**排除法之后剩下的唯一一条路**。

**② "不能跑 ksud post-fs-data → 模块系统不可用" —— 因果要说清**

模块不可用的**直接原因**是 LKM 阶段没有 overlay 挂载窗口（需要 `post-fs-data` 阶段把模块目录覆盖进 `/system`），
**不是** Permissive 导致的。即使在 Enforcing 下，late-load 的 KSU 同样无法完成这一步。
Permissive 影响的是"su 能不能跑通"，两件事要分开看。

**③ "两处凑合实现" —— 确实是 workaround，但各有原因**

| 实现 | 为什么这么写 | 怎么改进 |
| --- | --- | --- |
| `ksu_syscall_table` 换成 nop 表 | kprobe 模式下原 syscall 必须由内核自己继续执行，handler 只负责改参数。这是该钩子模型的必然结果，不是绕过 | 若改为"handler 自己执行 syscall"，需要能安全 `set_fs`/调用真实入口，收益不大 |
| `sp` 下方探测已映射页写字符串 | kprobe 上下文不能睡眠、不能分配用户页，只能写一块**已确证映射**的用户栈区域；现已用 `__get_user` 先探测再写 | 更干净的做法：在进程创建时预留一块用户可写页；或走 `bprm` 重定向（需要能 hook `bprm_check_security`，即回到 LSM 问题） |

### 0.3 明确不打算做的

- **不做隐藏**（SUSFS / Shamiko / avc_spoof）：分别需要 zygisk 与 LSM，两者在这台机器上都没有
- **`modules/selinux_fake` 不是"修问题"**：它只伪造 `/sys/fs/selinux/enforce` 的**读取结果**，`/proc/self/mountinfo`、`stat` 的 `st_dev`、或实际发起一次本该被拒的操作都能拆穿。它的用途是应付"只看这个文件"的检测 App；要内核真的 enforcing，它帮不上忙
- **不做常驻**：`boot.img` 改不了（BL 锁定，`devinfo` 为空、`oplus_sec` 有签名校验）
- **不适配其它机型**：没有第二台设备的实测条件，硬适配等于拿别人的机器当小白鼠

### 0.4 条件变化后的路线图

| 前提 | 立刻能做的事 |
| --- | --- |
| 解锁 BootLoader | 刷带 KSU 的 boot.img：sepolicy 注入恢复、su 不再依赖 Permissive、模块与隐藏能力全部回来 |
| 上游支持 5.4 的 policydb | 打开 `CONFIG_KSU_LSM_HOOKS`，把 su 放进 `u:r:su:s0`，`force_enforce=1` 即可 |
| 有第二台同 SoC 设备 | 把 kprobe 层抽成配置表（符号名 + syscall 号 + 处理函数），换机只改表 |

## 0.5 更新记录

- **2026-12-06**
  - 文档勘误：`permissive=0` 的含义此前写错了。它表示**这次检查没有被 permissive 放宽**（即当时 enforcing），
    不是"策略裁决结果"。因此"域决定一切"的说法目前**证据不足**（域与 enforce 状态在早前对照里同时变化），
    `TROUBLESHOOTING §2` 已给出待做的干净实验
  - 修复 `selinux_fake` 的卸载路径不对称：打开时走 `nsenter -t 1 -m`（挂进 PID 1 的 mount namespace），
    关闭/自愈时却只做本地 `umount`，会残留。现在三处（service / watch / action）都先 `nsenter` 再本地兜底

- **2026-12-05**
  - 修复 `seccomp` 拦截：管理器通过 magic `reboot()` 取 driver fd 会被 Android 的 seccomp 规则挡下（`ksu_seccomp_allow_cache` 在 5.4 是空实现），改为直接摘除当前进程的过滤器
    > 代价要说清：摘除是**永久**的（不是只放行 magic reboot），该进程之后不再有 seccomp；`filter=NULL` 会漏掉一个引用（可接受）
  - 优化性能：`newfstatat` / `faccessat` / `statx` 三个热点 kprobe 加回 **uid 过滤**——此前每个进程的每次 `stat` 都要 `strncpy_from_user`，是系统级卡顿与 ANR 的主因之一
  - 新增 `modules/selinux_fake`：把 `/sys/fs/selinux/enforce` 伪造成 `1`（**仅读取层伪装，内核仍为 permissive**），带 3 秒看门狗自愈
  - 新增 `modules/force_hz`：刷新率锁定，模块「动作」按钮一键开关
  - 新增 `scripts/start.sh`：一次 exploit 完成 permissive + `sys.boot_completed` + ksud + `insmod` + uid2000 自检
  - 新增 `docs/ENVIRONMENT.md`：记录两个本机特有坑（`sys.boot_completed` 的域限制、厂商守护周期性 `setenforce 1`）

---

## 1. 设备 / 内核（实测）

| 项目 | 值 |
| --- | --- |
| 机型 | realme RMX3361（真我 GT 大师版） |
| 平台 | lahaina SM7325，board `re507c` |
| 系统 | Android 13 / API 33，`RMX3361_13.1.0.161(CN01)` |
| 内核 | `5.4.254-qgki-gbc9e50096f48`（commit `bc9e50096f48`） |
| 页大小 | 4096 |
| VA/PA bits | 39 / 48 |
| 关键配置 | `CONFIG_LTO_CLANG=y`、`CONFIG_CFI_CLANG=y`、`CONFIG_CFI_CLANG_SHADOW=y`、`CONFIG_SHADOW_CALL_STACK=y`、`CONFIG_MODVERSIONS=y`、`CONFIG_MODULE_SIG=n`、`CONFIG_KALLSYMS_ALL=y` |
| BootLoader | **已锁**（`ro.boot.flash.locked=1`，`verifiedbootstate=green`） |
| kptr_restrict | 2（`/proc/kallsyms` 地址恒为 0） |

---

## 2. 为什么需要移植

### 2.1 上游分支在 late-load 下不可用

`rsuntk/KernelSU` 等旧分支只实现 LSM 钩子，依赖 `security_add_hooks()`：

```c
/* security/security.c */
void __init security_add_hooks(struct security_hook_list *hooks, int count, char *lsm);
```

`__init` 意味着这段代码在 `free_initmem()` 之后就被释放。**开机后再 `insmod` 调用它必然跳空 panic**。
（同理，`CONFIG_KSU_LSM_HOOKS` 在 LKM 场景下必须关闭，上游那条路径本来就只适用于「编进内核」。）

### 2.2 这颗内核的导出符号被裁剪过

模块共引用 158 个内核符号，其中 **25 个不可用**：

**存在但未导出（22 个）**

```
kallsyms_lookup_name   kallsyms_lookup   kallsyms_lookup_size_offset
init_mm                __set_fixmap      __flush_dcache_area
task_work_add          tasklist_lock     free_uid        alloc_uid
change_pid             set_fs_pwd        ns_get_path     mntns_operations
ext4_unregister_sysfs  selinux_state     selinux_blob_sizes
__tracepoint_sys_enter __arm64_sys_close __arm64_sys_setns  __arm64_sys_unshare
```

**内核里根本不存在（3 个）**

```
path_mount   path_umount   seccomp_filter_release      ← 只有 Android GKI 5.4 backport 才有
```

### 2.3 也就没有改写内核代码段的能力

`aarch64_insn_write` / `set_memory_rw` / `text_poke` 全部未导出，加上 2.2 里的
`init_mm`、`__set_fixmap`、`__flush_dcache_area`，意味着：

- 改不了 `sys_call_table`（.rodata）
- 改不了 `security_hook_heads`（.data..ro_after_init）
- `/proc/kallsyms` 因为 `kptr_restrict=2` 也查不到地址

**结论：唯一还能用的运行时钩子机制是 kprobe。**
`register_kprobe()` 是导出的，而且它内部会用内核自己的 kallsyms 解析符号名，
刚好绕开"符号未导出"和"用户态查不到地址"两个死结。

---

## 3. 实现

### 3.1 钩子层（`kernel/hook/arm64/syscall_hook.c` 全量重写）

| 系统调用 | 探针 | 作用 |
| --- | --- | --- |
| `__arm64_sys_execve` | kprobe pre | su 重定向 + 提权 |
| `__arm64_sys_execveat` | kprobe pre | 同上（execveat 形式） |
| `__arm64_sys_newfstatat` | kprobe pre | 让 `su` 看起来存在 |
| `__arm64_sys_faccessat` | kprobe pre | 同上 |
| `__arm64_sys_statx` | kprobe pre | 同上（Android 13 bionic 会走 statx） |
| `__arm64_sys_setresuid` | **kretprobe** | 需要返回值，走原有的 setuid 钩子 |

关键点一：**kprobe 看到的是包装函数的参数**

```c
asmlinkage long __arm64_sys_execve(const struct pt_regs *regs);
```

x0 是 `struct pt_regs *`，不是 `filename`。直接把它当 syscall 参数用，
`strncpy_from_user()` 会去解引用一个内核指针，稳定返回 `-EFAULT`。
上游为此准备了宏：

```c
#define PT_REAL_REGS(regs) ((struct pt_regs *)PT_REGS_PARM1(regs))
```

我们另外加了两个校验（指针必须在内核地址空间、`syscallno` 必须对得上），转换失败直接放行原 syscall。

关键点二：**handler 只改写参数，不自己执行系统调用**

```c
static int ksu_kp_pre(struct kprobe *p, struct pt_regs *regs)
{
        ...
        fn(s->nr, real);   /* 只改 regs / 用户内存 */
        return 0;          /* 原 syscall 继续跑 */
}
```

因此 `ksu_syscall_table[]` 被换成了全 `nop` 表：原有代码里所有
`return ksu_syscall_table[orig_nr](regs);` 都自动退化成"交给内核继续执行"。

### 3.2 符号解析（`kernel/infra/kprobe_lookup.c`）

```c
unsigned long ksu_kprobe_lookup(const char *name)
{
    struct kprobe kp = { .symbol_name = name };
    if (register_kprobe(&kp)) return 0;
    unsigned long addr = (unsigned long)kp.addr;
    unregister_kprobe(&kp);
    return addr;
}
```

**坑：绝不能在探测上下文里注册 kprobe。**
`register_kprobe()` 内部要 stop_machine/IPI 去改代码段；如果它在 kprobe/kretprobe
handler 里被调用，会直接死锁 → 几十秒后 **PMIC 看门狗**断电重启
（`ro.boot.bootreason = reboot,PMIC_WD`）。

所以所有需要惰性解析的符号（`task_work_add`、`alloc_uid`、`free_uid`、
`filp_open`、`kernel_write`、`filp_close`、`vfs_fsync`、`__arm64_sys_close`）
都在 `kernelsu_init()` 第一行 `ksu_kprobe_warmup()` 里一次性解析并缓存。

### 3.3 5.4 兼容层（`kernel/include/ksu_compat54.h` 等）

| 上游用法 | 5.4 现实 | 处理 |
| --- | --- | --- |
| `#include <linux/pgtable.h>` | 5.8 才有 | 补 `asm/pgtable.h` |
| `copy_{to,from}_user_nofault()` | 5.8 才有 | 映射到 `probe_kernel_{read,write}` |
| `copy_to_kernel_nofault()` | 5.11 才有 | 同上 |
| `strncpy_from_user_nofault()` | 5.10 才有 | **直接用 `strncpy_from_user()`**（见 3.4） |
| `security_inode_init_security_anon()` | 5.13 才有 | 空实现 |
| fsnotify `handle_inode_event` | 5.9 才拆出来 | 改写 `handle_event`（含签名/CFI 匹配） |
| `struct seccomp.filter_count` | 5.9 才有 | 版本守卫 |
| `clocksource->vdso_clock_mode` | 5.6 才有 | 版本守卫 |
| `TWA_RESUME` | 5.8 才有 | 定义成 `true` |
| `struct selinux_policy` / policydb 编辑 | 5.5 才拆分 | `sepolicy.c` / `rules.c` / `selinux_hide.c` 在 <5.5 编译为空实现 |

### 3.4 su 路径（`kernel/feature/sucompat.c`）

一次 `su` 实际走三步：

1. **stat / faccessat / statx**：把路径改写成真实存在的 su 落地文件，让 shell 认为 `su` 存在
2. **execve**：命中后把 creds 覆盖成 root，并把路径改写成同一个落地文件
3. 内核继续执行原 syscall，新程序以 root 身份启动

两个坑：

- **缓冲区**：`userspace_stack_buffer()` 会 `copy_to_user` 到用户栈指针下方，
  sp 靠近页边界时落到未映射页 → 在关抢占的 kprobe 里缺页 → 睡眠 → 看门狗复位。
  现在改成：长度相同就原地改写调用方字符串；否则在 `sp-64/256/1024/4096` 里
  先用 `__get_user` **探测确实已映射**再写。
- **落地位置**：不能用 `/data/adb/ksud`（`/data/adb` 是 `0700 root`，
  uid 2000 连目录都穿不过去，stat 依然 EACCES），必须放在世界可执行的目录，
  默认 `/data/local/tmp/ksud`（`0777`）。

提权用 `override_creds(ksu_cred)`（纯 RCU 指针交换，不睡眠），
execve 自己的 `prepare_exec_creds()` 会把它复制给新进程映像。

### 3.5 明确关掉的功能

| 功能 | 原因 |
| --- | --- |
| `avc_spoof` | 往 `slow_avc_audit` 挂 kprobe，那条路径每次 SELinux 拒绝都会走；App 一启动就是成百上千次 → 内核卡死 + 看门狗复位 |
| sepolicy 注入 / `selinux_hide` | 依赖 5.5+ 的 `struct selinux_policy` 拆分，5.4 没有 |
| LSM 钩子槽改写 | 需要写 .data..ro_after_init，本内核无此能力 |
| mount namespace 切换 / `uts_spoof` / KPM / ext4 sysfs nuke | 依赖未导出或不存在（`path_mount`、`uts_sem`、`set_fs_pwd`、`ext4_unregister_sysfs` 等） |

因此本移植**要求 SELinux 处于 Permissive**（提权脚本本来就会把它置为 permissive），
并且不做任何"隐藏"类功能。

---

## 4. 编译

需要 **目标设备对应的完整内核源码树**（含 vendor 部分）已经配置好。
本项目用 out-of-tree 方式编译，不修改内核树：

```bash
make -C /path/to/kernel/msm-5.4 \
     ARCH=arm64 CC=clang LD=ld.lld AR=llvm-ar NM=llvm-nm \
     OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip \
     CROSS_COMPILE=aarch64-linux-gnu- CLANG_TRIPLE=aarch64-linux-gnu- \
     M=/path/to/kernelsu kernel modules -j4
```

产物 `kernelsu.ko` 的 `vermagic` 必须与设备完全一致：

```
vermagic=5.4.254-qgki-gbc9e50096f48 SMP preempt mod_unload modversions aarch64
```

> 说明：`kernelsu` 里 `obj-$(CONFIG_KSU)` 需要内核 `.config` 里存在 `CONFIG_KSU=m`；
> `kernel/Kbuild` 末尾通过 `-include ksu_compat54.h` 注入兼容层。

---

## 5. 使用

```sh
# 1) 提权（ghostlock 系列 exploit，每次开机只能跑一次）
/data/local/tmp/ghostlock54 -s -c /data/local/tmp/load.sh

# load.sh 内部：
#   cp ksud /data/local/tmp/ksud && chmod 755
#   insmod /data/local/tmp/kernelsu.ko allow_shell=1

# 2) 验证
/system/bin/su -c id
# uid=0(root) gid=0(root) groups=0(root) context=u:r:shell:s0
```

管理器端使用 [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) 的 APK，
模块内嵌的期望签名：

```
size = 0x35c
sha256 = 947ae944f3de4ed4c21a7e4f7953ecf351bfa2b36239da37a34111ad29993eef
```

实测管理器可以识别内核（显示"工作中"，版本 35100-6）。

### 模块参数

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `allow_shell` | 0 | 允许 uid 2000 使用 su |
| `safe` | 0 | `1` = 不挂任何 kprobe；`2` = 只做最小初始化（用于排错） |
| `noextra` | 0 | 跳过 sulog / adb_root / file_wrapper |
| `su_exec` | `/data/local/tmp/ksud` | su 的落地目标（调试用） |
| `force_enforce` | 0 | 加载后是否把 SELinux 切回 enforcing（默认不动） |
| `spoof_release` / `spoof_version` | 空 | 版本号伪装（当前编译为空实现） |

---

## 6. 已知限制

1. **临时 root**：重启即失效，需要重新跑一次提权 + `insmod`
2. **一次开机只能跑一次提权**；模块加载后**不要 `rmmod`**（拆解路径未完全验证），也不要重跑 exploit
3. **必须保持 SELinux Permissive**：没有策略注入能力，enforcing 下 root 进程的行为会被拦
4. 所有"隐藏"类功能不可用（`selinux_hide`、`mount_hide`、`avc_spoof`、SUSFS）
5. **不要执行 `ksud post-fs-data`**：在 5.4 vendor 内核上会挂死并硬复位
6. 管理器里部分页面/开关会报错（依赖被裁剪的功能）

---

## 7. 排错

### 7.1 重启原因是看门狗

```sh
getprop ro.boot.bootreason
# reboot,PMIC_WD   -> 内核卡死（不是 oops/panic，拿不到 pstore）
```

常见卡死点及原因：

| 阶段 | 原因 |
| --- | --- |
| `insmod` 就重启 | 调用了 `__init` 段里的函数（如 `security_add_hooks`），或符号未导出 |
| 打开管理器就重启 | 在探测上下文里注册 kprobe（stop_machine 死锁）、`avc_spoof` 热路径钩子 |
| 执行 `su` 就重启 | kprobe 上下文里做了会睡眠的事（`prepare_creds`/`kern_path`/缺页） |

### 7.2 落盘进度标记

`infra/kmk.c` 会把每一步写进 `/data/local/tmp/ksu_boot.log` 并 `fsync`，
即使重启也能看到最后走到哪一步：

```
init: enter → init: warmup done → init: creds ok → init: resolver
→ init: kprobes begin/done → init: feature → … → init: done
```

ioctl 也会成对记录（`ioctl in cmd=0x…` / `ioctl out …`），可以直接定位是哪条命令崩的。

### 7.3 `su` 相关

| 现象 | 原因 |
| --- | --- |
| `inaccessible or not found` | `stat` 没被重定向成功（目标文件不可访问 / 缓冲区写入失败） |
| 执行了但还是 `uid=2000` | 落到 `sh` 之类而不是 su 目标，或 creds 没覆盖成功 |
| `dmesg` 里 `-14` | 把 kprobe 的 regs 当成了 syscall 参数（需要 `PT_REAL_REGS`） |

---

## 8. 与上游的差异

| 文件 | 改动 |
| --- | --- |
| `kernel/hook/arm64/syscall_hook.c` | **全量重写**：kprobe/kretprobe 实现，`ksu_syscall_table` 换成 nop 表；stat 类钩子加 uid 过滤 |
| `kernel/infra/seccomp_cache.c` | 5.4 无 action bitmap → 改为直接摘除 seccomp 过滤器（否则 magic reboot 被拦，管理器拿不到 fd） |
| `kernel/hook/arm64/patch_memory.c` | 置空（本内核无法写代码段） |
| `kernel/hook/lsm_hook.c` | 置空（无法改 LSM 钩子槽） |
| `kernel/infra/kprobe_lookup.c` | **新增**：丢弃式 kprobe 符号解析 + 初始化预热 |
| `kernel/infra/kmk.c` | **新增**：落盘进度标记 |
| `kernel/infra/symbol_resolver.c` | 改为 kprobe 解析 |
| `kernel/infra/su_mount_ns.c` | 置空（`path_mount`/`set_fs_pwd`/`ns_get_path` 不可用） |
| `kernel/feature/sucompat.c` | 新增 kprobe 模式分支（stat/faccessat/execve 三步）、安全缓冲区、`su_exec` 参数 |
| `kernel/feature/uts_spoof.c` / `kernel/selinux/inode.c` | 置空 |
| `kernel/selinux/sepolicy.c` / `rules.c` / `feature/selinux_hide.c` | <5.5 编译为空实现 |
| `kernel/selinux/selinux.c` | `setenforce`/`getenforce` 空实现；`selinux_cred()` 屏蔽（无 blob 偏移） |
| `kernel/policy/app_profile.c` | 去掉 `seccomp_filter_release`、`alloc_uid`/`free_uid` 改为运行时解析 |
| `kernel/manager/pkg_observer.c` | fsnotify `handle_event` 适配 5.4 |
| `kernel/include/ksu_compat54.h` | **新增**：5.4 兼容层（强制 include） |
| `kernel/core/init.c` | 加 `safe` / `noextra` / `force_enforce` 参数、`ksu_kprobe_warmup()`、落盘标记 |

---

## 9. 鸣谢

- [SukiSU-Ultra](https://github.com/SukiSU-Ultra/SukiSU-Ultra) —— 本项目的上游主体
- [KernelSU](https://github.com/tiann/KernelSU) —— 最原始的实现
- [rsuntk/KernelSU](https://github.com/rsuntk/KernelSU) —— 早期尝试用的分支
- [xiaoleGun/KernelSU_Action](https://github.com/xiaoleGun/KernelSU_Action) —— 内核编译流水线与 hook-mode 概念参考
- ghostlock 系列内核提权（[54gay/ghostlock54-OPPO-Reno7-5G](https://github.com/54gay/ghostlock54-OPPO-Reno7-5G)）
- iQOO Z5 的 `z5root` 方案 —— "不要 rmmod / 不要跑 post-fs-data" 的经验来源
- 真我 GT 大师版内核源码：[realme-kernel-opensource](https://github.com/realme-kernel-opensource)

## 10. License

沿用上游 [SukiSU-Ultra](https://github.com/SukiSU-Ultra/SukiSU-Ultra)：**GPL-3.0**
（内核部分源于 KernelSU，GPL-2.0）。

## 11. 免责声明

仅供**自己拥有的设备**上的学习与研究使用。
解锁/提权会削弱系统安全性，可能导致数据丢失、保修失效或设备变砖。
使用本项目的风险由你自己承担。

---

## 12. 每次开机的标准流程

```sh
/data/local/tmp/ghostlock54 -s -c /data/local/tmp/start.sh
```

`scripts/start.sh` 一次完成：压回 permissive → 设 `sys.boot_completed` →
装 `ksud` → `insmod` → 以 uid 2000 自测 `su -c id`。

一分钟版本：

```
enforce: Permissive
sys.boot_completed = 1
insmod rc=0
uid=0(root) gid=0(root) groups=0(root) context=u:r:shell:s0
```

> ⚠️ 踩坑记录（`sys.boot_completed` 为何 root 也设不了、厂商守护为何反复
> `setenforce 1`、看门狗重启的三种死锁点）都整理在
> [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md)，遇到问题先看它。

模块在 LKM 模式下**装得上但不生效**（缺 `post-fs-data` 的 overlay 挂载），
需要实际效果请用脚本，详见 TROUBLESHOOTING 第 5 条。
