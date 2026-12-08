using System;
using System.Diagnostics;
using System.Reflection;
using System.Security.Principal;

namespace iGCRGB.Core
{
    /// <summary>
    /// 管理员权限辅助。
    /// 主板灯走 iGameMBoard.dll 的 HID 通道，普通用户即可；内存灯走 ENE SMBus，
    /// 需要管理员权限才能在 GetDeviceCount 里枚举出设备。因此主程序保持 asInvoker，
    /// 只在用户明确要求时才提权重启，避免每次开机都弹 UAC。
    /// </summary>
    public static class ElevationHelper
    {
        private static bool? _elevated;

        public static bool IsElevated
        {
            get
            {
                if (_elevated.HasValue) return _elevated.Value;
                try
                {
                    using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
                    {
                        WindowsPrincipal principal = new WindowsPrincipal(identity);
                        _elevated = principal.IsInRole(WindowsBuiltInRole.Administrator);
                    }
                }
                catch
                {
                    _elevated = false;
                }
                return _elevated.Value;
            }
        }

        /// <summary>
        /// 以管理员身份重启自身。返回 false 表示用户取消了 UAC 或启动失败，
        /// 此时调用方应保持当前进程继续运行（主板灯仍然可用）。
        /// </summary>
        public static bool RestartElevated(string arguments)
        {
            try
            {
                string exe = Assembly.GetEntryAssembly() != null
                    ? Assembly.GetEntryAssembly().Location
                    : Process.GetCurrentProcess().MainModule.FileName;

                ProcessStartInfo psi = new ProcessStartInfo(exe, arguments ?? "");
                psi.UseShellExecute = true;
                psi.Verb = "runas";
                psi.WorkingDirectory = System.IO.Path.GetDirectoryName(exe) ?? Environment.CurrentDirectory;
                Process.Start(psi);

                AppLog.Info("已请求以管理员身份重启：" + exe);
                return true;
            }
            catch (Exception ex)
            {
                AppLog.Error("提权重启失败（用户可能取消了 UAC）", ex);
                return false;
            }
        }
    }
}
