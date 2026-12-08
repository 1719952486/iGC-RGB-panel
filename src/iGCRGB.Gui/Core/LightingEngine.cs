using System;
using System.Text;
using System.Threading;
using iGameAPI.Contracts.LED;
using iGameAPI.Contracts.LED.iGameLEDDevices;

namespace iGCRGB.Core
{
    public sealed class LightingEngine : IDisposable
    {
        private readonly object _lock = new object();
        private ILEDBase _board;
        private ILEDBase _dram;
        private iGameLEDDevice[] _dramDevices;
        private bool _initialized;

        public bool IsInitialized
        {
            get { lock (_lock) return _initialized; }
        }

        public string DeviceSummary { get; private set; }

        /// <summary>内存灯链路是否可用（设备数大于 0）。</summary>
        public bool DramAvailable { get; private set; }

        /// <summary>内存灯设备摘要，可用时非空。</summary>
        public string DramSummary { get; private set; }

        /// <summary>内存灯不可用的原因，便于界面上直接给出可操作的提示。</summary>
        public string DramError { get; private set; }

        /// <summary>初始化灯光链路，返回设备摘要。主板失败时抛异常；内存失败只记录原因。</summary>
        public string Initialize()
        {
            lock (_lock)
            {
                ShutdownInternal();
                try { iGameSpaceCalcAPI.iGameSpaceCalc_Stop(); } catch { }
                try { iGameEasyCalcAPI.iGameEasyCalc_Stop(); } catch { }
                Thread.Sleep(100);

                iGameSpaceCalcAPI.iGameSpaceCalc_Init();
                iGameEasyCalcAPI.iGameEasyCalc_Init();
                Thread.Sleep(100);

                _board = LEDFactory.CreateLEDDevice(iGameLEDDeviceType.MBoard);
                _board.Init();
                int count = _board.GetDeviceCount();
                if (count <= 0)
                    throw new InvalidOperationException("未检测到主板灯光设备（请确认没有同时运行 iGC）。");

                StringBuilder summary = new StringBuilder();
                iGameLEDDevice[] devices = _board.GetDeviceList();
                for (int i = 0; i < devices.Length; i++)
                {
                    if (i > 0) summary.Append(" / ");
                    summary.Append(devices[i].DeviceID);
                    if (devices[i].ChannelCount > 0)
                    {
                        summary.Append("（");
                        for (int c = 0; c < devices[i].ChannelCount; c++)
                        {
                            if (c > 0) summary.Append("+");
                            summary.Append(devices[i].Channel[c].Length);
                        }
                        summary.Append(" 颗灯珠）");
                    }
                }
                DeviceSummary = summary.ToString();

                _board.Set_EasyCalc_Effects();
                _initialized = true;
                AppLog.Info("灯光链路初始化成功：" + DeviceSummary);

                TryInitializeDram();
                return DeviceSummary;
            }
        }

        /// <summary>
        /// 初始化内存灯（DRAM）。内存灯属于可选设备：失败时只记录原因，不影响主板控制。
        /// 厂商实现走 SMBus / ENE 协议，通常需要管理员权限；非管理员时设备数为 0。
        /// </summary>
        private void TryInitializeDram()
        {
            DramAvailable = false;
            DramSummary = null;
            DramError = null;
            _dram = null;
            _dramDevices = null;

            try
            {
                _dram = LEDFactory.CreateLEDDevice(iGameLEDDeviceType.DRAM);
                if (_dram == null)
                {
                    DramError = "厂商组件没有返回内存设备对象（iGameDRAM.dll 可能缺失）。";
                    AppLog.Error("内存灯初始化失败：" + DramError);
                    return;
                }

                _dram.Init();
                int count = _dram.GetDeviceCount();
                if (count <= 0)
                {
                    DramError = ElevationHelper.IsElevated
                        ? "未检测到内存灯设备：可能是内存条不带灯，或型号不在厂商支持列表内。"
                        : "未检测到内存灯设备：内存灯需要管理员权限（SMBus 访问），请以管理员身份重启本程序。";
                    AppLog.Info("内存灯未就绪：" + DramError);
                    return;
                }

                iGameLEDDevice[] devices = _dram.GetDeviceList();
                if (devices == null || devices.Length == 0)
                {
                    DramError = "内存设备数为 " + count + "，但设备列表为空。";
                    AppLog.Error("内存灯初始化异常：" + DramError);
                    return;
                }

                StringBuilder sb = new StringBuilder();
                for (int i = 0; i < devices.Length; i++)
                {
                    if (i > 0) sb.Append(" / ");
                    string name = string.IsNullOrEmpty(devices[i].Name) ? devices[i].DeviceID : devices[i].Name;
                    sb.Append(name);
                    if (devices[i].ChannelCount > 0)
                    {
                        sb.Append("（");
                        for (int c = 0; c < devices[i].ChannelCount; c++)
                        {
                            if (c > 0) sb.Append("+");
                            sb.Append(devices[i].Channel[c].Length);
                        }
                        sb.Append(" 颗灯珠）");
                    }
                }
                DramSummary = sb.ToString();
                _dramDevices = devices;

                _dram.Set_EasyCalc_Effects();
                DramAvailable = true;
                AppLog.Info("内存灯链路初始化成功：" + DramSummary);
            }
            catch (Exception ex)
            {
                DramError = "内存灯初始化异常：" + ex.Message;
                AppLog.Error("内存灯初始化异常", ex);
                _dram = null;
                _dramDevices = null;
                DramAvailable = false;
            }
        }

        /// <summary>按配置下发灯效。主板与内存灯共用同一套灯效参数。</summary>
        public void Apply(LightingConfig config)
        {
            lock (_lock)
            {
                if (!_initialized || _board == null)
                    throw new InvalidOperationException("灯光设备尚未初始化。");

                EffectMeta meta = config.CurrentMeta;
                EffectData data = config.CurrentData;
                iGameEasyCalc_LEDParameter param = new iGameEasyCalc_LEDParameter(0);
                param.LEDType = config.SystemOn ? ParseEffect(meta.Key) : iGameEasyCalc_LEDType.Sleep;
                param.Color.R = (byte)data.R;
                param.Color.G = (byte)data.G;
                param.Color.B = (byte)data.B;
                param.Brightness = data.Bri / 255f;
                // iGC 的同步灯效里灵敏度固定 10；音乐类灯效放开给用户调
                param.Sensitivity = meta.IsMusic ? data.Sensitivity : 10;
                param.Speed = data.Speed;
                param.Direction = data.Dir;
                param.LEDCount = ResolveLedCount();
                param.FPS = config.Fps;

                iGameEasyCalcAPI.iGameEasyCalc_Calc_Effects(param);

                if (param.LEDType == iGameEasyCalc_LEDType.StatusDisplay)
                {
                    iGameEasyCalc_StateRealityData state = new iGameEasyCalc_StateRealityData(true);
                    state.temperature_Reality = config.StateTemp;
                    state.temperature_Min = config.StateLow;
                    state.temperature_Max = config.StateHigh;
                    iGameEasyCalcAPI.iGameEasyCalc_Set_StateReality(state);
                }

                ApplyDram(config);

                AppLog.Info(string.Format("已应用灯效：{0}（亮度 {1}，颜色 {2},{3},{4}，速度 {5}）",
                    param.LEDType, data.Bri, data.R, data.G, data.B, data.Speed));
            }
        }

        /// <summary>
        /// 字典序的 LED 总数：主板灯珠数 + 内存灯珠数。厂商的灯效计算器按这个数量
        /// 生成整条 RGB 数据，各设备再从中取自己那一段，所以必须把内存灯一起算进去。
        /// </summary>
        private int ResolveLedCount()
        {
            int total = CountLeds(_board);
            if (DramAvailable && _dram != null)
                total += CountLeds(_dram);
            return total > 0 ? total : 100;
        }

        private static int CountLeds(ILEDBase device)
        {
            int total = 0;
            try
            {
                iGameLEDDevice[] devices = device.GetDeviceList();
                if (devices == null) return 0;
                for (int i = 0; i < devices.Length; i++)
                {
                    for (int c = 0; c < devices[i].ChannelCount; c++)
                        total += devices[i].Channel[c].Length;
                }
            }
            catch
            {
                return 0;
            }
            return total;
        }

        /// <summary>
        /// 内存灯单独开关与亮度缩放。灯效本身跟随主板参数，这里只做设备级增益，
        /// 因此不会和厂商的灯效计算线程抢参数。
        /// </summary>
        private void ApplyDram(LightingConfig config)
        {
            if (!DramAvailable || _dram == null || _dramDevices == null) return;

            try
            {
                _dram.SetFPS(config.Fps);

                bool on = config.DramEnabled && config.SystemOn;
                float scale = config.DramScale <= 0 ? 0f : (config.DramScale >= 100 ? 1f : config.DramScale / 100f);

                for (int d = 0; d < _dramDevices.Length; d++)
                {
                    iGameLEDDevice device = _dramDevices[d];
                    _dram.SetEnable(device, on);
                    int channels = device.ChannelCount;
                    for (int c = 0; c < channels; c++)
                    {
                        try { _dram.SetChannelCalibration(d, c, scale, scale, scale); }
                        catch { }
                    }
                }

                AppLog.Info(string.Format("内存灯：{0}，亮度缩放 {1}%", on ? "启用" : "关闭", config.DramScale));
            }
            catch (Exception ex)
            {
                AppLog.Error("内存灯下发失败", ex);
            }
        }

        private static iGameEasyCalc_LEDType ParseEffect(string key)
        {
            try
            {
                object value = Enum.Parse(typeof(iGameEasyCalc_LEDType), key, true);
                return (iGameEasyCalc_LEDType)value;
            }
            catch
            {
                return iGameEasyCalc_LEDType.Tune;
            }
        }

        public void Shutdown()
        {
            lock (_lock)
            {
                ShutdownInternal();
            }
        }

        private void ShutdownInternal()
        {
            _initialized = false;
            _board = null;
            _dram = null;
            _dramDevices = null;
            DramAvailable = false;
            DramSummary = null;
            DramError = null;
            try { iGameEasyCalcAPI.iGameEasyCalc_Stop(); } catch { }
            try { iGameSpaceCalcAPI.iGameSpaceCalc_Stop(); } catch { }
        }

        public void Dispose()
        {
            Shutdown();
        }
    }
}
