# 本机环境特有的两个坑（RMX3361 · 越狱模式）

这两个问题不是模块的 bug，是 realme 这颗 ROM 的行为。**同一个机型、同一个 ROM 的人都会遇到**，
在别的机型上不一定复现。

---

## 坑 1：`sys.boot_completed` 改不了，ksud 报 `Android is Booting!`

表现：

```
$ setprop sys.boot_completed 1
Failed to set property 'sys.boot_completed' to '1'.
See dmesg for error reason.

$ getprop sys.boot_completed
0
```

而 `getprop dev.bootcomplete` 已经是 `1`、`init.svc.bootanim` 已经是 `stopped`——
**系统其实早就启动完了**，只是这个属性没被置上。

dmesg 里能看到真正原因：

```
init: Unable to set property 'sys.boot_completed' from uid:0 gid:0 pid:...:
      SELinux permission check failed
avc: denied { set } for property=sys.boot_completed
     scontext=u:r:untrusted_app:s0:...
     tcontext=u:object_r:boot_status_prop:s0
     tclass=property_service permissive=0
```

关键在 `scontext` 和 `permissive=0`：

- 即使 `id` 显示 `uid=0(root)`，只要 SELinux 域是 `u:r:untrusted_app*`，
  这条属性照样被拒；**`getenforce` 显示 Permissive 也没用**（这条检查不受 permissive 影响）
- 换成 `runas 1000`（system uid）同样被拒
- `ksud resetprop` 也不行，它内部还是走 `__system_property_set`

**唯一能成功的方式**：在 `ghostlock` 提权出来的 **`u:r:kernel:s0`** 域里执行。

```sh
/data/local/tmp/ghostlock54 -s -c /data/local/tmp/bootfix.sh
```

另外注意：即使成功，`setprop` 本身仍会打印 `Failed to set property ...`，
但紧接着 `getprop` 读出来是 `1`——**以 `getprop` 的结果为准**。

为什么必须设它：`ksud module install` / `services` / `post-fs-data` 前会检查，
不满足就 `Error: Android is Booting!` 直接退出。

---

## 坑 2：SELinux 会被厂商守护**周期性切回 Enforcing**

表现：`getenforce` 此刻是 `Permissive`，但过一会儿某个操作就被 SELinux 拒了，
再查 `getenforce` 又变回 `Permissive`（时序上抓不到）。

实测时间线（同一次开机）：

```
11:51:35  setprop 失败  (permissive=0)   ← 那一刻是 enforcing
11:52:30  getenforce → Permissive
11:55:11  setprop 失败  (permissive=0)   ← 又变回 enforcing
11:57:54  setprop 失败  (permissive=0)   ← 仍是 enforcing
```

对应现象就是「有时能用、有时 not found / 有时莫名失败」。

**处理**：每次使用前重新压一次，写在脚本最前面：

```sh
echo 0 > /sys/fs/selinux/enforce
```

> 这套 LKM 方案的所有环节（`insmod`、`su` 重定向、`ksud`、属性设置）都依赖 Permissive。
> 一旦被切回 Enforcing，会出现各种"不是 bug 的 bug"。

---

## 因此：一次开机只需要跑一条命令

`ghostlock` 系列 exploit **一个开机周期只能跑一次**（第二次会硬重启）。
所以把所有事情合并进 `scripts/start.sh`，顺序是：

```
1) echo 0 > /sys/fs/selinux/enforce      # 压回 permissive
2) setprop sys.boot_completed 1          # 供 ksud 使用
3) cp ksud-sukisu-v3.0.0 → /data/local/tmp/ksud   # 世界可执行
4) insmod kernelsu.ko allow_shell=1
5) runas 2000 /system/bin/su -c id       # 以 uid 2000 自测真实链路
```

```sh
/data/local/tmp/ghostlock54 -s -c /data/local/tmp/start.sh
```

成功的样子：

```
enforce: Permissive
sys.boot_completed = 1
ksud ok: 8704240 bytes
insmod rc=0
uid=0(root) gid=0(root) groups=0(root) context=u:r:kernel:s0
```

---

## 附：`runas` 小工具

`prebuilt/runas <uid> <command...>`：先 `setgid/setuid` 到指定 uid，再 `execvp`。
aarch64 静态链接，用来以 `uid 2000` 验证 su 链路（以 uid 0 测试会被 sucompat 直接跳过，
因为 uid 0 本来就是 root）。

```sh
/data/local/tmp/runas 2000 /system/bin/su -c id
```
