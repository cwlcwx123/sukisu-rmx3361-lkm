# 本机环境实测记录（RMX3361 · 越狱模式）

这些不是模块的 bug，是 realme 这颗 ROM 的行为特征。
**同一机型、同一 ROM 会复现**，别的机型不一定。

---

## 结论先行

1. `sys.boot_completed` **只有 `u:r:kernel:s0` 域能写**，`untrusted_app*` / `shell` 域即使 `uid=0` 也会被策略拒绝
2. 即使写成功，它**会被系统重置回 0**（实测 32 分钟后变回 0）→ 不能依赖它持久
3. `ghostlock` 类 exploit **一次开机只能跑一次** → 所有需要 root + kernel 域的操作必须塞进同一次执行
4. **不存在**"厂商守护周期性把 SELinux 切回 Enforcing"——已用对照实验证伪，见文末

所以本项目的标准做法是：`scripts/start.sh` 一次做完所有事，不依赖任何"事后还能补"的状态。

---

## 坑 1：`sys.boot_completed` 写不了 / 会丢

### 现象

```
$ setprop sys.boot_completed 1
Failed to set property 'sys.boot_completed' to '1'.
See dmesg for error reason.

$ getprop sys.boot_completed
0
```

而 `dev.bootcomplete` 已经是 `1`、`init.svc.bootanim` 已经是 `stopped`——系统其实早已启动完毕。

### dmesg 里的真相

```
init: Unable to set property 'sys.boot_completed' from uid:0 gid:0 pid:...:
      SELinux permission check failed
avc: denied { set } for property=sys.boot_completed
     scontext=u:r:untrusted_app:s0:...
     tcontext=u:object_r:boot_status_prop:s0
     tclass=property_service
```

决定成败的是 **scontext（调用者的 SELinux 域）**，不是 uid、也不是全局 permissive 模式：

| 调用者域 | uid | 结果 |
| --- | --- | --- |
| `u:r:untrusted_app:s0` | 0 | ❌ 拒绝 |
| `u:r:untrusted_app_30:s0` | 0 | ❌ 拒绝 |
| `u:r:untrusted_app:s0` + `runas 1000` | 1000 | ❌ 拒绝 |
| `u:r:kernel:s0`（exploit 子进程） | 0 | ✅ **成功** |

`ksud resetprop` 也不行，它内部仍然走 `__system_property_set`。

### 两个额外的坑

- 即使成功，`setprop` **仍可能打印 `Failed to set property ...`**，但紧接着 `getprop` 读出来是 `1` → **以 `getprop` 为准**
- 这个值是**临时的**：实测同一次开机里，32 分钟后它自己变回了 `0`

### 它为什么重要

`ksud module install` / `services` / `post-fs-data` 前会检查这个属性，
不满足就 `Error: Android is Booting!` 直接退出。

### 正确做法

在 exploit 的那一次执行里设置：

```sh
/data/local/tmp/ghostlock54 -s -c /data/local/tmp/start.sh
```

`start.sh` 的顺序是：压 permissive → 设 `sys.boot_completed` → 装 ksud → `insmod` → 自测。
要装模块也一并放进这次执行（`scripts/start.sh` 里的 `EXTRA_MODULES` 列表），
**不要指望事后还能补**。

---

## 坑 2：一次开机只能跑一次 exploit

`ghostlock` 系列在成功后必须走 keeper 逻辑，**同一开机周期内再跑一次会硬重启**。

因此不能这样拆开做：

```
bootfix.sh   ← 用掉了这一次
load.sh      ← 跑不了
```

必须合并。`scripts/start.sh` 就是合并版。

---

## 坑 3（已证伪）：并没有守护在切 Enforcing

早前怀疑"厂商守护周期性 `setenforce 1`"，实测**不成立**。

实验方法：连续采样 `/sys/fs/selinux/enforce`，中间做一次对照。

```
# 冻结所有 keycheck（疑似 OPLUS 完整性校验）
for p in $(pidof keycheck); do kill -STOP $p; done
# 观察 7 分钟  -> enforce 全程 = 0

# 解冻
for p in $(pidof keycheck); do kill -CONT $p; done
# 再观察 6 分钟 -> enforce 依旧全程 = 0
```

结论：

- `keycheck` 与 SELinux 模式无关
- **没有任何进程在切换 enforce**，exploit 设的 Permissive 会一直保持

那为什么 AVC 里会出现 `permissive=0`？
因为它记录的是**策略裁决结果**（这条规则本身不允许），而不是"当前全局是否 enforcing"。
permissive 模式下内核会放行并记录，但 property_service 的这条检查表现为拒绝——
所以真正起作用的是**域**，见坑 1。

---

## 附：`prebuilt/runas`

`runas <uid> <command...>`：`setgid/setuid` 到指定 uid 后 `execvp`。aarch64 静态链接。

用途：以 `uid 2000` 验证 su 链路。**不能拿 uid 0 测**——sucompat 对 uid 0 直接跳过
（uid 0 本来就是 root，不需要 su）。

```sh
/data/local/tmp/runas 2000 /system/bin/su -c id
# uid=0(root) gid=0(root) groups=0(root) context=u:r:shell:s0
```
