using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace SourceOccupation.FileLockInspector
{
    public sealed class LockingProcessRecord
    {
        public int ProcessId { get; set; }
        public string ApplicationName { get; set; }
        public string ServiceShortName { get; set; }
        public string ApplicationType { get; set; }
        public bool IsRestartable { get; set; }
        public int TerminalSessionId { get; set; }
    }

    public static class RestartManagerInterop
    {
        private const int CchRmSessionKey = 32;
        private const int CchRmMaxAppName = 255;
        private const int CchRmMaxSvcName = 63;
        private const int ErrorSuccess = 0;
        private const int ErrorMoreData = 234;

        public static LockingProcessRecord[] GetLockingProcesses(string targetPath)
        {
            if (string.IsNullOrWhiteSpace(targetPath))
            {
                throw new ArgumentException("A target path is required.", "targetPath");
            }

            uint sessionHandle;
            string sessionKey = Guid.NewGuid().ToString("N");
            int result = RmStartSession(out sessionHandle, 0, sessionKey);

            if (result != ErrorSuccess)
            {
                throw new Win32Exception(result, "Unable to start a Restart Manager session.");
            }

            try
            {
                string[] resources = new string[] { targetPath };
                result = RmRegisterResources(sessionHandle, (uint)resources.Length, resources, 0, null, 0, null);

                if (result != ErrorSuccess)
                {
                    throw new Win32Exception(result, "Unable to register the target resource.");
                }

                uint processInfoNeeded = 0;
                uint processInfoCount = 0;
                uint rebootReasons = 0;

                result = RmGetListEmpty(sessionHandle, out processInfoNeeded, ref processInfoCount, IntPtr.Zero, ref rebootReasons);

                if (result == ErrorSuccess && processInfoNeeded == 0)
                {
                    return new LockingProcessRecord[0];
                }

                if (result != ErrorMoreData)
                {
                    throw new Win32Exception(result, "Unable to query the list of locking processes.");
                }

                RM_PROCESS_INFO[] processInfo = new RM_PROCESS_INFO[processInfoNeeded];
                processInfoCount = processInfoNeeded;
                result = RmGetList(sessionHandle, out processInfoNeeded, ref processInfoCount, processInfo, ref rebootReasons);

                if (result != ErrorSuccess)
                {
                    throw new Win32Exception(result, "Unable to read the locking process details.");
                }

                List<LockingProcessRecord> records = new List<LockingProcessRecord>((int)processInfoCount);

                for (int index = 0; index < processInfoCount; index++)
                {
                    RM_PROCESS_INFO process = processInfo[index];
                    records.Add(
                        new LockingProcessRecord
                        {
                            ProcessId = process.Process.dwProcessId,
                            ApplicationName = process.strAppName ?? string.Empty,
                            ServiceShortName = process.strServiceShortName ?? string.Empty,
                            ApplicationType = process.ApplicationType.ToString(),
                            IsRestartable = process.bRestartable,
                            TerminalSessionId = (int)process.TSSessionId
                        });
                }

                return records.ToArray();
            }
            finally
            {
                RmEndSession(sessionHandle);
            }
        }

        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
        private static extern int RmStartSession(out uint pSessionHandle, int dwSessionFlags, string strSessionKey);

        [DllImport("rstrtmgr.dll")]
        private static extern int RmEndSession(uint pSessionHandle);

        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
        private static extern int RmRegisterResources(
            uint pSessionHandle,
            uint nFiles,
            string[] rgsFileNames,
            uint nApplications,
            [In] RM_UNIQUE_PROCESS[] rgApplications,
            uint nServices,
            string[] rgsServiceNames);

        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode, EntryPoint = "RmGetList")]
        private static extern int RmGetListEmpty(
            uint dwSessionHandle,
            out uint pnProcInfoNeeded,
            ref uint pnProcInfo,
            IntPtr rgAffectedApps,
            ref uint lpdwRebootReasons);

        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode, EntryPoint = "RmGetList")]
        private static extern int RmGetList(
            uint dwSessionHandle,
            out uint pnProcInfoNeeded,
            ref uint pnProcInfo,
            [In, Out] RM_PROCESS_INFO[] rgAffectedApps,
            ref uint lpdwRebootReasons);

        [StructLayout(LayoutKind.Sequential)]
        private struct RM_UNIQUE_PROCESS
        {
            public int dwProcessId;
            public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
        }

        private enum RM_APP_TYPE
        {
            RmUnknownApp = 0,
            RmMainWindow = 1,
            RmOtherWindow = 2,
            RmService = 3,
            RmExplorer = 4,
            RmConsole = 5,
            RmCritical = 1000
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct RM_PROCESS_INFO
        {
            public RM_UNIQUE_PROCESS Process;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = CchRmMaxAppName + 1)]
            public string strAppName;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = CchRmMaxSvcName + 1)]
            public string strServiceShortName;

            public RM_APP_TYPE ApplicationType;
            public uint AppStatus;
            public uint TSSessionId;

            [MarshalAs(UnmanagedType.Bool)]
            public bool bRestartable;
        }
    }
}
