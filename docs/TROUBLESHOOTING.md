# 排错手册 / Troubleshooting

这份文档记录的是**真机实测踩到的坑**，按"现象 → 原因 → 解法"组织。
如果你也在 realme RMX3361（或同代 OPPO/realme 5.4 vendor 内核）上跑这套 LKM，
下面 1～4 条**你几乎一定会遇到**。

---

## 1. `Error: Android is Booting!`

**现象**

```
$ ksud module install xxx.zip
Error: Android is Booting!
```

或者管理器装模块时直接失败。

**原因**

`ksud` 在做任何模块操作前会检查：

```rust
if getprop("sys.boot_completed") != "1" { bail!("Android is Booting!") }
```

而某些 ROM 上 `sys.boot_completed` 可能一直是 `0`（即便 `dev.bootcomplete=1`、
`init.svc.bootanim=stopped`，系统其实早就起来了）。

**为什么 root 也设不了**

```
init: Unable to set property 'sys.boot_completed' from uid:0 gid:0:
      SELinux permission check failed
avc: denied { set } for property=sys.boot_completed
     scontext=u:r:untrusted_app:s0 tcontext=u:object_r:boot_status_prop:s0
     permissive=0
```

两个要点：

1. `boot_status_prop` 这条策略**只对 `u:r:kernel:s0` / `init` / `system_server` 放行**，
   `untrusted_app` 域即使 `uid=0` 也会被拒
2. 但要精确一点：**"被拒"只在 enforcing 下成立**。全局 permissive 时这条 AVC 会被放行
   （日志里是 `permissive=1`），与被拒是两回事
3. 无论哪种模式，在**提权程序的 root 子进程**（`u:r:kernel:s0`）里做都可靠 —— 这是目前的推荐做法

**解法**

放在提权脚本里，和 `insmod` 同一次执行：

```sh
echo 0 > /sys/fs/selinux/enforce      # 见第 2 条
setprop sys.boot_completed 1
```

> 注意：`setprop` 可能仍打印 `Failed to set property ...`，但 `getprop` 读出来是 `1`
> —— 值已经写进去了，那个返回值不可信，**以 `getprop` 为准**。

---

## 2. `getenforce` 是 Permissive，操作却仍被 SELinux 拒绝

**现象**

```sh
$ getenforce
Permissive
$ setprop sys.boot_completed 1
Failed to set property ...
$ dmesg | grep avc | tail -1
... permissive=0        ← 明明 permissive 却判为拒绝
```

**原因（第二次修正）**

先给结论：**现有证据不足以区分"域"和"enforce 状态"这两个变量**。下面把错误和实验都写清楚。

要纠正一个关键点：AVC 里的 `permissive=` 不是"策略裁决结果"，
而是**这次检查有没有被 permissive 放宽**：

- 全局 `setenforce 0` 时，拒绝记成 `permissive=1`
- 只有真正 enforcing（或 `AVC_STRICT`）时才是 `permissive=0`

所以日志里出现 `permissive=0`，本身就说明**记录它的那一刻内核在 enforcing**，
这和"全局一直是 Permissive"是矛盾的。而早前那张"域决定成败"的对照表：

| 用例 | 域 | 当时的 enforce |
| --- | --- | --- |
| ❌ 失败（MT 的 root、`runas 1000`） | `u:r:untrusted_app*` | 很可能仍是 `1` |
| ✅ 成功（exploit 子进程） | `u:r:kernel:s0` | exploit 已经压成 `0` |

**两个变量一起变了，无法归因到域。**

**待做的干净对照（只变域、不变 enforce）**

```sh
echo 0 > /sys/fs/selinux/enforce
cat /sys/fs/selinux/enforce       # 必须是 0
dmesg -C                          # 清空，便于观察新产生的 AVC

setprop sys.boot_completed 1                             # ① untrusted_app (uid 0)
ghostlock54 -s -c 'setprop sys.boot_completed 1'         # ② u:r:kernel:s0

dmesg | grep avc | tail -5        # 看 permissive= 字段
```

判读：

- 若 ① 成功 → "域论"被否，真正的决定因素是 **enforce 状态**
- 若 ① 失败且新 AVC 为 `permissive=1` → 才说明这条检查不完全是普通 AVC，**域**才是原因

**临时解法**（两种结论下都成立）：在 exploit 的 kernel 域里、permissive 状态下完成这些操作。

## 3. 一操作就重启，`ro.boot.bootreason = reboot,PMIC_WD`

**这是看门狗（hardware watchdog）**，含义是**内核卡死了几十秒**，不是 oops、不是主动重启。
`pstore` 通常读不到，所以只能靠"落盘日志"定位。

三个我们踩过的死锁点：

### 3.1 在 kprobe handler 里注册 kprobe

`register_kprobe()` 内部要 stop_machine/IPI 去改代码段。
在探测上下文（抢占已关）里调用它会直接死锁 → 看门狗复位。

**解法**：所有需要运行时解析的符号在 `kernelsu_init()` 里一次性解析并缓存，
handler 里只查缓存。见 `kernel/infra/kprobe_lookup.c` 的 `ksu_kprobe_warmup()`。

### 3.2 在 kprobe handler 里做会睡眠的事

包括但不限于：`prepare_creds()`、`kern_path()`、`copy_to_user()` 到未映射页。

**解法**：

- 提权改成 `override_creds()`（纯 RCU 指针交换），让 execve 自己的
  `prepare_exec_creds()` 把 root cred 复制给新映像
- 路径存在性检查改成**初始化时缓存一次**，不在 handler 里 `kern_path`
- 改写用户态路径时，长度相同就原地覆盖；否则先用 `__get_user` 探测目标页**已映射**再写

### 3.3 `avc_spoof` 的 `slow_avc_audit` kprobe

它挂在 SELinux 每次拒绝都会走的热路径上。App 一启动就是成百上千次调用，
直接把机器拖死。

**解法**：本移植里**已永久关闭** `avc_spoof`（见 `kernel/core/init.c`）。

### 定位手段

`kernel/infra/kmk.c` 会把每一步写进 `/data/local/tmp/ksu_boot.log` 并 `fsync`，
重启后看最后一行就是死点：

```
init: enter → init: warmup done → init: creds ok → …
→ init: kprobes begin/done → … → init: done
```

ioctl 也会成对记录（`ioctl in cmd=0x…` / `ioctl out …`）。

---

## 4. `su: inaccessible or not found`

**原因**：`su` 的落地文件不可访问。最常见的是放在 `/data/adb/ksud` ——
`/data/adb` 是 `0700 root`，**uid 2000 连目录都穿不过去**，
重定向后 `stat` 依然返回 `EACCES`，shell 就认为"不存在"。

**解法**：放到世界可执行的目录，例如 `/data/local/tmp/ksud`（目录 `0777`）。

相关细节：

- `stat/faccessat/statx` 三个 syscall 都要重定向，否则 `mksh` 在 exec 之前
  自己 `stat` 一下发现不存在，**根本不会走到 `execve`**
- 重定向时不要用 `userspace_stack_buffer()`（写用户栈，可能缺页 → 见 3.2）

---

## 5. 模块装上了但不生效

**原因**：KSU 的模块靠开机 `post-fs-data` 阶段挂 overlay 才会真正生效。
在 LKM（越狱）模式下：

- 我们**不能**执行 `ksud post-fs-data`（在 5.4 vendor 内核上会卡死 → 看门狗）
- 所以模块文件只是躺在 `/data/adb/modules/<id>`，系统里的文件不会被替换，
  `service.sh` 也不会被执行

**结论**：这套方案里，"装模块"只对管理器的列表有意义，**不要指望它改变系统**。
需要实际效果（隐藏痕迹等）请写脚本，用 `setprop` / `mount` 显式完成。

---

## 6. 其它注意事项

| 事项 | 说明 |
|---|---|
| 一次开机只能跑一次提权 | 跑第二次大概率硬重启 |
| 不要 `rmmod kernelsu` | 拆解路径未完全验证；要重来请重启 |
| 不要 `ksud post-fs-data` | 见第 5 条 |
| `tsec == NULL!` / `transive domain failed.` | 预期噪音，SELinux blob 已被 stub，permissive 下不影响 |
| `ksu fd installed: N for pid X` | 管理器拿到 fd 了，正常 |

---

## 7. 每次开机的标准流程

```sh
/data/local/tmp/ghostlock54 -s -c /data/local/tmp/start.sh
```

`scripts/start.sh` 内部顺序（**顺序很关键**）：

1. `echo 0 > /sys/fs/selinux/enforce`（确保 permissive；本条只在 exploit 的 kernel 域里可靠）
2. `setprop sys.boot_completed 1`
3. 安装 `ksud` 到 `/data/local/tmp/ksud`（世界可执行）
4. `insmod kernelsu.ko allow_shell=1`
5. 用 uid 2000 自测 `su -c id`（`runas` 降权，测的才是真实路径）

成功标志：

```
enforce: Permissive
sys.boot_completed = 1
insmod rc=0
uid=0(root) gid=0(root) groups=0(root) context=u:r:shell:s0
```
