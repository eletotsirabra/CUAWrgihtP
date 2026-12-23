# Windows 11 上的 CUAWright 与 Qwen3.8-Flash

本仓库保存 2026 年 12 月 23 日的 Webwright 浏览器实验环境。上游为 [Microsoft CUAWright 35dbcf38](https://github.com/microsoft/CUAWright/commit/35dbcf389ce2d9a77eb22f539c79a1274ea53559)。`src/`、测试、扩展、原始许可证及 NOTICE 均保留。新增的部署脚本位于 `scripts/`。构建镜像时 Dockerfile 获取指定的上游提交，运行容器时只读挂载当前检出的 `src/`。

## 恢复运行环境

1. 用 Git 克隆此版本，在仓库根目录打开 PowerShell。运行器通过 Git 读取当前提交号，单独解压源码 ZIP 会缺少这项信息。
2. 使用 Windows 11、Git、Docker Desktop 和 Linux 容器。原环境采用 Docker VMM、Windows Hypervisor Platform 和开机加载的虚拟机监控程序。脚本会核查本地 `desktop-linux` 上下文、VMM 后端、虚拟化状态以及 `E:\DockerData` 下的虚拟磁盘。Docker CLI 可来自 PATH 或 `E:\Docker\resources\bin`。换用其他盘符前先检查 `scripts/vmm.ps1`、`common.ps1` 和 `docker_status.ps1` 中的路径。
3. 在仓库根目录运行以下命令建立空的运行目录。只在 Docker Desktop 的文件共享设置中添加本仓库下的 `src`、`scripts`、`configs`、`data`、`outputs`、`workspace` 和 `logs`。换目录克隆后请检查共享路径。

```powershell
'data','outputs','workspace','logs' | ForEach-Object {
    [void][IO.Directory]::CreateDirectory((Join-Path $PWD $_))
}
docker compose --env-file .env.example config --quiet
.\scripts\docker_build.ps1
.\scripts\docker_doctor.ps1
.\scripts\docker_smoke_test.ps1
```

构建需要联网获取上游源码和镜像依赖。镜像标签为 `cuawright-research:local`，与原环境同名。已使用该镜像的机器可先验证现有镜像。容器限制为 4 CPU、4 GiB 内存和 512 个进程。仓库不包含 Docker 虚拟磁盘、已构建镜像、主机账户信息或个人运行数据。

## 预览与执行

默认只预览，不启动 Docker 或调用模型。

```powershell
.\experiments\hust-math\Start-HUST-Math.ps1
```

准备实际运行时，在当前 PowerShell 会话提供百炼中国内地的 Responses 接口地址。主机为 `dashscope.aliyuncs.com`，HTTPS 路径为 `/compatible-mode/v1/responses`。可通过临时变量 `CUA_RESPONSES_URL` 提供，留空则启动器会询问。为避免向其他服务发送密钥，启动器会校验主机和路径。

```powershell
.\experiments\hust-math\Start-HUST-Math.ps1 -Run
```

该命令会调用付费模型。按提示输入 API Key，避免在命令行、YAML、任务文本和版本控制中写入密钥。启动器会临时清除继承的 `CUA_API_KEY`，执行完恢复原环境。项目级默认配置为 `configs/local_openai.yaml`，本次实验由启动器覆盖模型和预算。通用入口为 `scripts/docker_run.ps1`。

每轮生成独立的 `outputs/hust_math/`、`workspace/hust_math/` 和 `logs/hust_math/` 子目录。以 `run_status.json` 和最终提交轮次为准。网页内容及模型生成的程序均须视为不可信输入，避免在宿主机直接运行生成的脚本。

## 版本范围

部署文件按原始版本保留，包含依赖锁、Compose 配置、Dockerfile、公共 YAML、空白变量模板和 13 个运行及诊断脚本。实验启动器相对仓库根目录定位文件，模型服务地址改由运行时提供。原始实验提示词和[汇总结果](../experiments/hust-math/README.md)一并保存。机器安装报告、私人配置、教师资料、调试日志及页面缓存未纳入版本。
