using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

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
        private const int SystemExtendedHandleInformation = 64;
        private const int StatusInfoLengthMismatch = unchecked((int)0xC0000004);
        private const uint ProcessDupHandle = 0x0040;
        private const uint DuplicateSameAccess = 0x00000002;
        private const uint FileTypeDisk = 0x0001;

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

        public static LockingProcessRecord[] GetDirectoryHandleProcesses(string targetPath)
        {
            if (string.IsNullOrWhiteSpace(targetPath))
            {
                throw new ArgumentException("A target path is required.", "targetPath");
            }

            string normalizedTargetPath = NormalizePath(targetPath);
            List<LockingProcessRecord> matches = new List<LockingProcessRecord>();
            HashSet<int> matchedProcessIds = new HashSet<int>();
            SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX[] systemHandles = GetSystemHandles();
            Dictionary<int, IntPtr> processHandles = new Dictionary<int, IntPtr>();
            IntPtr currentProcessHandle = GetCurrentProcess();

            try
            {
                foreach (SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX handleEntry in systemHandles)
                {
                    int processId = handleEntry.UniqueProcessId.ToInt32();

                    if (processId <= 0 || matchedProcessIds.Contains(processId))
                    {
                        continue;
                    }

                    IntPtr sourceProcessHandle = OpenProcessHandle(processHandles, processId);

                    if (sourceProcessHandle == IntPtr.Zero)
                    {
                        continue;
                    }

                    IntPtr duplicatedHandle;
                    if (!DuplicateHandle(
                            sourceProcessHandle,
                            handleEntry.HandleValue,
                            currentProcessHandle,
                            out duplicatedHandle,
                            0,
                            false,
                            DuplicateSameAccess))
                    {
                        continue;
                    }

                    try
                    {
                        if (GetFileType(duplicatedHandle) != FileTypeDisk)
                        {
                            continue;
                        }

                        string handlePath = TryGetPathFromHandle(duplicatedHandle);

                        if (string.IsNullOrWhiteSpace(handlePath))
                        {
                            continue;
                        }

                        if (!string.Equals(handlePath, normalizedTargetPath, StringComparison.OrdinalIgnoreCase))
                        {
                            continue;
                        }

                        matchedProcessIds.Add(processId);
                        matches.Add(
                            new LockingProcessRecord
                            {
                                ProcessId = processId,
                                ApplicationName = string.Empty,
                                ServiceShortName = string.Empty,
                                ApplicationType = "DirectoryHandle",
                                IsRestartable = false,
                                TerminalSessionId = 0
                            });
                    }
                    finally
                    {
                        CloseHandle(duplicatedHandle);
                    }
                }
            }
            finally
            {
                foreach (KeyValuePair<int, IntPtr> processHandle in processHandles)
                {
                    if (processHandle.Value != IntPtr.Zero)
                    {
                        CloseHandle(processHandle.Value);
                    }
                }
            }

            return matches.ToArray();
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

        [DllImport("ntdll.dll")]
        private static extern int NtQuerySystemInformation(
            int systemInformationClass,
            IntPtr systemInformation,
            int systemInformationLength,
            out int returnLength);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(
            uint processAccess,
            [MarshalAs(UnmanagedType.Bool)] bool inheritHandle,
            int processId);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DuplicateHandle(
            IntPtr hSourceProcessHandle,
            IntPtr hSourceHandle,
            IntPtr hTargetProcessHandle,
            out IntPtr lpTargetHandle,
            uint dwDesiredAccess,
            [MarshalAs(UnmanagedType.Bool)] bool bInheritHandle,
            uint dwOptions);

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetCurrentProcess();

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint GetFileType(IntPtr hFile);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandle(
            IntPtr hFile,
            StringBuilder lpszFilePath,
            uint cchFilePath,
            uint dwFlags);

        private static SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX[] GetSystemHandles()
        {
            int bufferLength = 0x10000;
            IntPtr buffer = IntPtr.Zero;

            try
            {
                while (true)
                {
                    buffer = Marshal.AllocHGlobal(bufferLength);
                    int returnLength;
                    int status = NtQuerySystemInformation(
                        SystemExtendedHandleInformation,
                        buffer,
                        bufferLength,
                        out returnLength);

                    if (status == ErrorSuccess)
                    {
                        long handleCountValue = IntPtr.Size == 8
                            ? Marshal.ReadInt64(buffer)
                            : Marshal.ReadInt32(buffer);
                        int handleCount = handleCountValue > int.MaxValue
                            ? int.MaxValue
                            : (int)handleCountValue;
                        int entryOffset = IntPtr.Size * 2;
                        int entrySize = Marshal.SizeOf(typeof(SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX));
                        SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX[] entries = new SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX[handleCount];

                        for (int index = 0; index < handleCount; index++)
                        {
                            IntPtr entryPtr = IntPtr.Add(buffer, entryOffset + (index * entrySize));
                            entries[index] = (SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX)Marshal.PtrToStructure(
                                entryPtr,
                                typeof(SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX));
                        }

                        return entries;
                    }

                    Marshal.FreeHGlobal(buffer);
                    buffer = IntPtr.Zero;

                    if (status != StatusInfoLengthMismatch)
                    {
                        throw new Win32Exception(status, "Unable to enumerate system handles.");
                    }

                    bufferLength = Math.Max(bufferLength * 2, returnLength + 0x1000);
                }
            }
            finally
            {
                if (buffer != IntPtr.Zero)
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }
        }

        private static IntPtr OpenProcessHandle(Dictionary<int, IntPtr> processHandles, int processId)
        {
            IntPtr processHandle;

            if (processHandles.TryGetValue(processId, out processHandle))
            {
                return processHandle;
            }

            processHandle = OpenProcess(ProcessDupHandle, false, processId);
            processHandles[processId] = processHandle;
            return processHandle;
        }

        private static string TryGetPathFromHandle(IntPtr handle)
        {
            uint bufferLength = 1024;
            StringBuilder pathBuilder = new StringBuilder((int)bufferLength);
            uint charactersWritten = GetFinalPathNameByHandle(handle, pathBuilder, bufferLength, 0);

            if (charactersWritten == 0)
            {
                return string.Empty;
            }

            if (charactersWritten >= bufferLength)
            {
                pathBuilder = new StringBuilder((int)charactersWritten + 1);
                charactersWritten = GetFinalPathNameByHandle(handle, pathBuilder, (uint)pathBuilder.Capacity, 0);

                if (charactersWritten == 0)
                {
                    return string.Empty;
                }
            }

            return NormalizePath(pathBuilder.ToString());
        }

        private static string NormalizePath(string path)
        {
            if (string.IsNullOrWhiteSpace(path))
            {
                return string.Empty;
            }

            string normalizedPath = path;

            if (normalizedPath.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase))
            {
                normalizedPath = @"\\" + normalizedPath.Substring(8);
            }
            else if (normalizedPath.StartsWith(@"\\?\", StringComparison.OrdinalIgnoreCase))
            {
                normalizedPath = normalizedPath.Substring(4);
            }

            normalizedPath = Path.GetFullPath(normalizedPath);

            if (normalizedPath.Length > 3 && normalizedPath.EndsWith(@"\", StringComparison.Ordinal))
            {
                normalizedPath = normalizedPath.TrimEnd('\\');
            }

            return normalizedPath;
        }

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

        [StructLayout(LayoutKind.Sequential)]
        private struct SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX
        {
            public IntPtr Object;
            public IntPtr UniqueProcessId;
            public IntPtr HandleValue;
            public uint GrantedAccess;
            public ushort CreatorBackTraceIndex;
            public ushort ObjectTypeIndex;
            public uint HandleAttributes;
            public uint Reserved;
        }
    }
}
