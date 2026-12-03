import 'dart:ffi';
import 'dart:io';
import 'dart:math';

// Win32 JOBOBJECT_EXTENDED_LIMIT_INFORMATION, using native alignment and
// pointer-sized SIZE_T / ULONG_PTR fields (Windows x64 and arm64).
final class _BasicLimits extends Struct {
  @Int64()
  external int perProcessUserTimeLimit;
  @Int64()
  external int perJobUserTimeLimit;
  @Uint32()
  external int limitFlags;
  @UintPtr()
  external int minimumWorkingSetSize;
  @UintPtr()
  external int maximumWorkingSetSize;
  @Uint32()
  external int activeProcessLimit;
  @UintPtr()
  external int affinity;
  @Uint32()
  external int priorityClass;
  @Uint32()
  external int schedulingClass;
}

final class _IoCounters extends Struct {
  @Uint64()
  external int readOperationCount;
  @Uint64()
  external int writeOperationCount;
  @Uint64()
  external int otherOperationCount;
  @Uint64()
  external int readTransferCount;
  @Uint64()
  external int writeTransferCount;
  @Uint64()
  external int otherTransferCount;
}

final class _ExtendedLimits extends Struct {
  external _BasicLimits basic;
  external _IoCounters io;
  @UintPtr()
  external int processMemoryLimit;
  @UintPtr()
  external int jobMemoryLimit;
  @UintPtr()
  external int peakProcessMemoryUsed;
  @UintPtr()
  external int peakJobMemoryUsed;
}

// Win32 FLASHWINFO; the HWND field uses native pointer alignment.
final class _FlashInfo extends Struct {
  @Uint32()
  external int size;
  external Pointer<Void> window;
  @Uint32()
  external int flags;
  @Uint32()
  external int count;
  @Uint32()
  external int timeout;
}

// STARTUPINFOW and PROCESS_INFORMATION; Windows native pointer alignment.
final class _StartupInfo extends Struct {
  @Uint32()
  external int cb;
  external Pointer<Uint16> reserved;
  external Pointer<Uint16> desktop;
  external Pointer<Uint16> title;
  @Uint32()
  external int x;
  @Uint32()
  external int y;
  @Uint32()
  external int xSize;
  @Uint32()
  external int ySize;
  @Uint32()
  external int xCountChars;
  @Uint32()
  external int yCountChars;
  @Uint32()
  external int fillAttribute;
  @Uint32()
  external int flags;
  @Uint16()
  external int showWindow;
  @Uint16()
  external int reserved2Size;
  external Pointer<Uint8> reserved2;
  external Pointer<Void> stdInput;
  external Pointer<Void> stdOutput;
  external Pointer<Void> stdError;
}

final class _ProcessInfo extends Struct {
  external Pointer<Void> process;
  external Pointer<Void> thread;
  @Uint32()
  external int processId;
  @Uint32()
  external int threadId;
}

enum UpdateLaunchResult { started, cancelled, failed }

/// Owns non-inheritable Windows handles for the entire process lifetime.
/// Do not close the job handle while the application is running: doing so
/// would terminate the application itself, as well as its children.
class WindowsProcessGuard {
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _alloc = _kernel
      .lookupFunction<
        Pointer<Void> Function(Uint32, UintPtr),
        Pointer<Void> Function(int, int)
      >('LocalAlloc');
  static final _free = _kernel
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');
  static final _close = _kernel
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CloseHandle');
  static final _lastError = _kernel
      .lookupFunction<Uint32 Function(), int Function()>(
        'GetLastError',
        isLeaf: true,
      );
  static Pointer<Void> _job = nullptr;
  static String? _jobToken;

  static String _randomToken() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
  static Pointer<Void> _instance = nullptr;
  static bool _alreadyRunning = false;

  static bool get alreadyRunning => _alreadyRunning;

  static bool get active => _job != nullptr && _instance != nullptr;

  static Pointer<Uint16> _wide(String text) {
    final data = text.codeUnits;
    final memory = _alloc(0x40, (data.length + 1) * 2).cast<Uint16>();
    if (memory == nullptr) throw StateError('LocalAlloc failed');
    final buffer = memory.asTypedList(data.length + 1);
    buffer.setRange(0, data.length, data);
    return memory;
  }

  /// Read-only SCM check. Only ERROR_SERVICE_DOES_NOT_EXIST proves absence.
  /// Access denied, stopped services and unexpected errors are not absence.
  static bool moonRoadServiceMissing() {
    if (!Platform.isWindows) return false;
    Pointer<Void> scm = nullptr;
    Pointer<Void> service = nullptr;
    Pointer<Uint16> name = nullptr;
    try {
      final api = DynamicLibrary.open('advapi32.dll');
      final openScm = api.lookupFunction<
          Pointer<Void> Function(Pointer<Uint16>, Pointer<Uint16>, Uint32),
          Pointer<Void> Function(Pointer<Uint16>, Pointer<Uint16>, int)
      >('OpenSCManagerW');
      final openService = api.lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Pointer<Uint16>, Uint32),
          Pointer<Void> Function(Pointer<Void>, Pointer<Uint16>, int)
      >('OpenServiceW');
      final close = api.lookupFunction<Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)>('CloseServiceHandle');
      final lastError = _lastError;
      final setLastError = _kernel.lookupFunction<Void Function(Uint32),
          void Function(int)>('SetLastError', isLeaf: true);
      name = _wide('MoonRoad.Service');
      scm = openScm(nullptr, nullptr, 1); // SC_MANAGER_CONNECT
      if (scm == nullptr) return false;
      try {
        setLastError(0);
        service = openService(scm, name, 4); // SERVICE_QUERY_STATUS
        final error = lastError();
        return service == nullptr && error == 1060;
      } finally {
        if (service != nullptr) close(service);
        close(scm);
      }
    } catch (_) {
      return false;
    } finally {
      if (name != nullptr) _free(name.cast<Void>());
    }
  }

  /// Null means no startup error; check alreadyRunning before starting the UI.
  /// Called before the UI and before starting any network child process.
  static String? initialize() {
    if (!Platform.isWindows || active) return null;
    Pointer<Void> instance = nullptr;
    Pointer<Void> job = nullptr;
    try {
      final createMutex = _kernel
          .lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Int32, Pointer<Uint16>),
            Pointer<Void> Function(Pointer<Void>, int, Pointer<Uint16>)
          >('CreateMutexW', isLeaf: true);
      final setLastError = _kernel
          .lookupFunction<Void Function(Uint32), void Function(int)>(
            'SetLastError',
            isLeaf: true,
          );
      final lastError =
          _lastError; // Resolve before CreateMutexW sets last error.
      final name = _wide(r'Global\MoonRoad.Desktop.SingleInstance.8b64fd20');
      int mutexError;
      try {
        setLastError(0);
        instance = createMutex(nullptr, 0, name);
        mutexError = lastError();
      } finally {
        _free(name.cast<Void>());
      }
      if (mutexError == 183) {
        // ERROR_ALREADY_EXISTS
        _alreadyRunning = true;
        // main() activates the existing window and exits before runApp().
        return null;
      }
      if (instance == nullptr) {
        return 'Не удалось получить блокировку MoonRoad (Windows $mutexError). '
            'Проверьте, не запущен ли другой экземпляр.';
      }
      final createJob = _kernel
          .lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Uint16>),
            Pointer<Void> Function(Pointer<Void>, Pointer<Uint16>)
          >('CreateJobObjectW');
      final setJob = _kernel
          .lookupFunction<
            Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Uint32),
            int Function(Pointer<Void>, int, Pointer<Void>, int)
          >('SetInformationJobObject');
      final current = _kernel
          .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
            'GetCurrentProcess',
          );
      final assign = _kernel
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Void>),
            int Function(Pointer<Void>, Pointer<Void>)
          >('AssignProcessToJobObject');
      // A random name lets the elevated installer query *our* job, rather
      // than rejecting harmless jobs owned by Windows or the installer.
      // No change to job limits, membership or child inheritance.
      final jobToken = _randomToken();
      final jobName = _wide('Local\\MoonRoad.Guard.$jobToken');
      int jobError;
      try {
        setLastError(0);
        job = createJob(nullptr, jobName);
        jobError = lastError();
      } finally {
        _free(jobName.cast<Void>());
      }
      if (job == nullptr || jobError == 183) {
        return 'Не удалось создать защиту Xray (Windows $jobError).';
      }
      final size = sizeOf<_ExtendedLimits>();
      final limits = _alloc(0x40, size).cast<_ExtendedLimits>();
      if (limits == nullptr) {
        return 'Не удалось выделить память для защиты Xray.';
      }
      try {
        limits.ref.basic.limitFlags =
            0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if (setJob(job, 9, limits.cast<Void>(), size) == 0) {
          return 'Не удалось настроить защиту Xray (Windows ${_lastError()}).';
        }
      } finally {
        _free(limits.cast<Void>());
      }
      // A job containing the parent automatically contains normal children
      // at creation time. No interval between Process.start and assignment.
      if (assign(job, current()) == 0) {
        return 'Не удалось активировать защиту Xray (Windows ${_lastError()}). '
            'Запустите MoonRoad вне отладчика.';
      }
      _job = job;
      _jobToken = jobToken;
      _instance = instance;
      return null;
    } catch (_) {
      return 'Не удалось инициализировать защиту процессов Windows.';
    } finally {
      if (!active) {
        if (job != nullptr) _close(job);
        if (instance != nullptr) _close(instance);
      }
    }
  }

  /// Restore the existing visible Flutter window without starting a new VPN.
  /// Only a process that detected the existing mutex may use this path.
  static void activateExistingWindow() {
    if (!Platform.isWindows || !alreadyRunning) return;
    Pointer<Uint16> windowClass = nullptr;
    Pointer<Uint16> windowTitle = nullptr;
    Pointer<Uint32> owner = nullptr;
    Pointer<_FlashInfo> flashInfo = nullptr;
    try {
      final user = DynamicLibrary.open('user32.dll');
      final find = user
          .lookupFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Uint16>,
              Pointer<Uint16>,
            ),
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Uint16>,
              Pointer<Uint16>,
            )
          >('FindWindowExW');
      final windowPid = user
          .lookupFunction<
            Uint32 Function(Pointer<Void>, Pointer<Uint32>),
            int Function(Pointer<Void>, Pointer<Uint32>)
          >('GetWindowThreadProcessId');
      final minimized = user
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('IsIconic');
      final show = user
          .lookupFunction<
            Int32 Function(Pointer<Void>, Int32),
            int Function(Pointer<Void>, int)
          >('ShowWindowAsync');
      final foreground = user
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('SetForegroundWindow');
      final flash = user
          .lookupFunction<
            Int32 Function(Pointer<_FlashInfo>),
            int Function(Pointer<_FlashInfo>)
          >('FlashWindowEx');
      windowClass = _wide('FLUTTER_RUNNER_WIN32_WINDOW');
      windowTitle = _wide('MoonRoad');
      owner = _alloc(0x40, sizeOf<Uint32>()).cast<Uint32>();
      if (owner == nullptr) return;

      // Flutter creates a native HWND before running Dart. Skip our own HWND
      // and include the hidden main window when it is in the tray.
      // Retry briefly if the first instance is still rendering its first frame.
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsedMilliseconds < 2000) {
        Pointer<Void> previous = nullptr;
        while (true) {
          final window = find(nullptr, previous, windowClass, windowTitle);
          if (window == nullptr || window == previous) break;
          previous = window;
          if (windowPid(window, owner) == 0 || owner.value == pid) {
            continue;
          }
          if (minimized(window) != 0) {
            show(window, 9); // SW_RESTORE, preserve normal/maximized state.
          } else {
            show(window, 5); // SW_SHOW, including a window hidden to tray.
          }
          // Windows can deny focus stealing; request taskbar attention instead.
          if (foreground(window) == 0) {
            flashInfo = _alloc(0x40, sizeOf<_FlashInfo>()).cast<_FlashInfo>();
            if (flashInfo != nullptr) {
              flashInfo.ref
                ..size = sizeOf<_FlashInfo>()
                ..window = window
                ..flags =
                    3 // FLASHW_ALL: caption and taskbar.
                ..count = 3
                ..timeout = 0;
              flash(flashInfo);
            }
          }
          return;
        }
        sleep(const Duration(milliseconds: 100));
      }
      stderr.writeln('MoonRoad: existing window was not found.');
    } catch (_) {
      // Do not start another instance or show a modal dialog on this path.
      stderr.writeln('MoonRoad: could not activate the existing window.');
    } finally {
      if (flashInfo != nullptr) _free(flashInfo.cast<Void>());
      if (owner != nullptr) _free(owner.cast<Void>());
      if (windowTitle != nullptr) _free(windowTitle.cast<Void>());
      if (windowClass != nullptr) _free(windowClass.cast<Void>());
    }
  }

  static void restoreOwnWindow() => _withOwnWindow((user, window) {
    final show = user
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('ShowWindowAsync');
    final foreground = user
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('SetForegroundWindow');
    show(window, 9);
    foreground(window);
  });

  static void setCaptionTheme(bool dark) => _withOwnWindow((user, window) {
    final set = DynamicLibrary.open('dwmapi.dll')
        .lookupFunction<
          Int32 Function(Pointer<Void>, Uint32, Pointer<Void>, Uint32),
          int Function(Pointer<Void>, int, Pointer<Void>, int)
        >('DwmSetWindowAttribute');
    final value = _alloc(0x40, sizeOf<Int32>()).cast<Int32>();
    if (value == nullptr) return;
    try {
      value.value = dark ? 1 : 0;
      if (set(window, 20, value.cast<Void>(), sizeOf<Int32>()) != 0) {
        set(window, 19, value.cast<Void>(), sizeOf<Int32>());
      }
    } finally {
      _free(value.cast<Void>());
    }
  });

  static void _withOwnWindow(
    void Function(DynamicLibrary, Pointer<Void>) action,
  ) {
    if (!Platform.isWindows) return;
    Pointer<Uint16> cls = nullptr, title = nullptr;
    Pointer<Uint32> owner = nullptr;
    try {
      final user = DynamicLibrary.open('user32.dll');
      final find = user
          .lookupFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Uint16>,
              Pointer<Uint16>,
            ),
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Uint16>,
              Pointer<Uint16>,
            )
          >('FindWindowExW');
      final getPid = user
          .lookupFunction<
            Uint32 Function(Pointer<Void>, Pointer<Uint32>),
            int Function(Pointer<Void>, Pointer<Uint32>)
          >('GetWindowThreadProcessId');
      cls = _wide('FLUTTER_RUNNER_WIN32_WINDOW');
      title = _wide('MoonRoad');
      owner = _alloc(0x40, sizeOf<Uint32>()).cast<Uint32>();
      if (owner == nullptr) return;
      Pointer<Void> previous = nullptr;
      while (true) {
        final window = find(nullptr, previous, cls, title);
        if (window == nullptr || window == previous) return;
        previous = window;
        if (getPid(window, owner) != 0 && owner.value == pid) {
          action(user, window);
          return;
        }
      }
    } catch (_) {
      /* Optional desktop appearance/window fallback. */
    } finally {
      if (owner != nullptr) _free(owner.cast<Void>());
      if (title != nullptr) _free(title.cast<Void>());
      if (cls != nullptr) _free(cls.cast<Void>());
    }
  }

  /// Verify actual membership before allowing the child to receive a config.
  static bool protects(int pid) {
    if (!Platform.isWindows || !active) return false;
    Pointer<Void> child = nullptr;
    Pointer<Int32> result = nullptr;
    try {
      final open = _kernel
          .lookupFunction<
            Pointer<Void> Function(Uint32, Int32, Uint32),
            Pointer<Void> Function(int, int, int)
          >('OpenProcess');
      final inJob = _kernel
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Int32>),
            int Function(Pointer<Void>, Pointer<Void>, Pointer<Int32>)
          >('IsProcessInJob');
      child = open(0x1000, 0, pid); // PROCESS_QUERY_LIMITED_INFORMATION
      if (child == nullptr) return false;
      result = _alloc(0x40, sizeOf<Int32>()).cast<Int32>();
      return result != nullptr &&
          inJob(child, _job, result) != 0 &&
          result.value != 0;
    } catch (_) {
      return false;
    } finally {
      if (result != nullptr) _free(result.cast<Void>());
      if (child != nullptr) _close(child);
    }
  }

  // Keep a read-only handle without write/delete sharing while rehashing and
  // initiating UAC. The handle is non-inheritable and is closed on failure/exit.
  static Pointer<Void> _updateFileLock = nullptr;

  static bool lockUpdateFile(String path) {
    if (!Platform.isWindows || _updateFileLock != nullptr) return false;
    Pointer<Uint16> name = nullptr;
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) return false;
      final open = _kernel.lookupFunction<
          Pointer<Void> Function(Pointer<Uint16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, Pointer<Void>),
          Pointer<Void> Function(Pointer<Uint16>, int, int, Pointer<Void>, int, int, Pointer<Void>)>('CreateFileW');
      name = _wide(path);
      final handle = open(name, 0x80000000, 1, nullptr, 3, 0x80, nullptr);
      if (handle == nullptr || handle == Pointer<Void>.fromAddress(-1)) return false;
      _updateFileLock = handle;
      return true;
    } catch (_) {
      return false;
    } finally {
      if (name != nullptr) _free(name.cast<Void>());
    }
  }

  static void unlockUpdateFile() {
    if (_updateFileLock != nullptr) {
      _close(_updateFileLock);
      _updateFileLock = nullptr;
    }
  }

  // The guard's only configured limit is KILL_ON_JOB_CLOSE. Enable explicit
  // breakaway just for the suspended helper creation, then restore the limit
  // before the helper can execute. Never enable SILENT_BREAKAWAY_OK.
  static bool _setUpdateBreakaway(bool allowed) {
    final setJob = _kernel.lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int, Pointer<Void>, int)>('SetInformationJobObject');
    final size = sizeOf<_ExtendedLimits>();
    final limits = _alloc(0x40, size).cast<_ExtendedLimits>();
    if (limits == nullptr) return false;
    try {
      limits.ref.basic.limitFlags = 0x2000 | (allowed ? 0x0800 : 0);
      return setJob(_job, 9, limits.cast<Void>(), size) != 0;
    } finally {
      _free(limits.cast<Void>());
    }
  }

  static void _terminateHelper(Pointer<Void> process) {
    if (process == nullptr) return;
    final terminate = _kernel.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int)>('TerminateProcess');
    terminate(process, 1);
  }

  // Use an explicit executable path and an argument vector without embedded
  // quotes. Both paths refer to files, not directories ending in backslash.
  static Pointer<Void> _startUpdateHelper(String path, String language,
      String token, String jobToken) {
    Pointer<Uint16> exe = nullptr, command = nullptr, directory = nullptr;
    Pointer<_StartupInfo> startup = nullptr;
    Pointer<_ProcessInfo> process = nullptr;
    Pointer<Int32> inJob = nullptr;
    var transferred = false;
    try {
      final executable = Platform.resolvedExecutable;
      if ([executable, path].any((value) =>
          value.contains('"') || value.contains('\u0000') ||
          value.contains('\r') || value.contains('\n'))) return nullptr;
      exe = _wide(executable);
      command = _wide('"$executable" --moonroad-update-helper "$path" '
          '${language == 'en' ? 'en' : 'ru'} $pid $token $jobToken');
      directory = _wide(File(executable).parent.path);
      startup = _alloc(0x40, sizeOf<_StartupInfo>()).cast<_StartupInfo>();
      process = _alloc(0x40, sizeOf<_ProcessInfo>()).cast<_ProcessInfo>();
      inJob = _alloc(0x40, sizeOf<Int32>()).cast<Int32>();
      if (startup == nullptr || process == nullptr || inJob == nullptr) return nullptr;
      startup.ref.cb = sizeOf<_StartupInfo>();
      final create = _kernel.lookupFunction<
          Int32 Function(Pointer<Uint16>, Pointer<Uint16>, Pointer<Void>, Pointer<Void>, Int32, Uint32, Pointer<Void>, Pointer<Uint16>, Pointer<_StartupInfo>, Pointer<_ProcessInfo>),
          int Function(Pointer<Uint16>, Pointer<Uint16>, Pointer<Void>, Pointer<Void>, int, int, Pointer<Void>, Pointer<Uint16>, Pointer<_StartupInfo>, Pointer<_ProcessInfo>)>('CreateProcessW');
      final queryJob = _kernel.lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Int32>),
          int Function(Pointer<Void>, Pointer<Void>, Pointer<Int32>)>('IsProcessInJob');
      final resume = _kernel.lookupFunction<
          Uint32 Function(Pointer<Void>), int Function(Pointer<Void>)>('ResumeThread');
      // Resolve the native calls before changing the job. No awaits while
      // the breakaway permission is enabled. No handles are inherited.
      if (!_setUpdateBreakaway(true)) return nullptr;
      var created = false;
      var restored = false;
      try {
        created = create(exe, command, nullptr, nullptr, 0,
            0x01000000 | 0x00000004, // BREAKAWAY_FROM_JOB | SUSPENDED
            nullptr, directory, startup, process) != 0;
      } finally {
        restored = _setUpdateBreakaway(false);
      }
      if (!created || !restored) return nullptr;
      // Fail closed if a host job or Windows policy prevented breakaway.
      if (queryJob(process.ref.process, _job, inJob) == 0 || inJob.value != 0) return nullptr;
      if (resume(process.ref.thread) != 1) return nullptr;
      transferred = true;
      return process.ref.process;
    } finally {
      if (process != nullptr) {
        if (process.ref.process != nullptr && !transferred) {
          _terminateHelper(process.ref.process);
          _close(process.ref.process);
        }
        if (process.ref.thread != nullptr) _close(process.ref.thread);
        _free(process.cast<Void>());
      }
      if (startup != nullptr) _free(startup.cast<Void>());
      if (inJob != nullptr) _free(inJob.cast<Void>());
      for (final pointer in [exe, command, directory]) {
        if (pointer != nullptr) _free(pointer.cast<Void>());
      }
    }
  }

  /// Wait for the limited helper to exit and the asInvoker setup wrapper to
  /// signal readiness. The wrapper must see a token-bound marker and a normal
  /// parent exit before it opens the ordinary installation wizard.
  static Future<UpdateLaunchResult> launchUpdate(String path, String language) async {
    final jobToken = _jobToken;
    if (!Platform.isWindows || !active || _updateFileLock == nullptr || jobToken == null) {
      return UpdateLaunchResult.failed;
    }
    Pointer<Void> ready = nullptr, failed = nullptr, helper = nullptr;
    Pointer<Uint16> readyName = nullptr, failedName = nullptr;
    Pointer<Uint32> exitCode = nullptr;
    var helperExited = false;
    try {
      final token = _randomToken();
      final createEvent = _kernel.lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Int32, Int32, Pointer<Uint16>),
          Pointer<Void> Function(Pointer<Void>, int, int, Pointer<Uint16>)>('CreateEventW');
      final wait = _kernel.lookupFunction<
          Uint32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('WaitForSingleObject');
      final getExitCode = _kernel.lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint32>),
          int Function(Pointer<Void>, Pointer<Uint32>)>('GetExitCodeProcess');
      final lastError = _lastError;
      readyName = _wide('Local\\MoonRoad.Update.$token');
      failedName = _wide('Local\\MoonRoad.Update.$token.Failed');
      ready = createEvent(nullptr, 1, 0, readyName);
      final readyError = lastError();
      if (ready == nullptr || readyError == 183) return UpdateLaunchResult.failed;
      failed = createEvent(nullptr, 1, 0, failedName);
      final failedError = lastError();
      if (failed == nullptr || failedError == 183) return UpdateLaunchResult.failed;
      exitCode = _alloc(0x40, sizeOf<Uint32>()).cast<Uint32>();
      if (exitCode == nullptr) return UpdateLaunchResult.failed;
      helper = _startUpdateHelper(path, language, token, jobToken);
      if (helper == nullptr) return UpdateLaunchResult.failed;
      final elapsed = Stopwatch()..start();
      int? helperExitTime;
      while (elapsed.elapsedMilliseconds < 120000) {
        if (wait(failed, 0) != 258) return UpdateLaunchResult.failed;
        if (!helperExited) {
          final state = wait(helper, 0);
          if (state == 0) {
            helperExited = true;
            helperExitTime = elapsed.elapsedMilliseconds;
            if (getExitCode(helper, exitCode) == 0) return UpdateLaunchResult.failed;
            if (exitCode.value == 2) return UpdateLaunchResult.cancelled;
            if (exitCode.value != 0) return UpdateLaunchResult.failed;
          } else if (state != 258) {
            return UpdateLaunchResult.failed;
          }
        }
        final readyState = wait(ready, 0);
        if (readyState != 0 && readyState != 258) return UpdateLaunchResult.failed;
        if (helperExited && readyState == 0) {
          final marker = File('$path.ready');
          marker.createSync(exclusive: true);
          marker.writeAsStringSync(token, flush: true);
          return UpdateLaunchResult.started;
        }
        if (helperExitTime != null && elapsed.elapsedMilliseconds - helperExitTime >= 45000) {
          return UpdateLaunchResult.failed;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return UpdateLaunchResult.failed;
    } catch (_) {
      return UpdateLaunchResult.failed;
    } finally {
      if (helper != nullptr) {
        if (!helperExited) _terminateHelper(helper);
        _close(helper);
      }
      if (exitCode != nullptr) _free(exitCode.cast<Void>());
      if (failed != nullptr) _close(failed);
      if (ready != nullptr) _close(ready);
      if (failedName != nullptr) _free(failedName.cast<Void>());
      if (readyName != nullptr) _free(readyName.cast<Void>());
    }
  }

  static void showStartupError(String message) {
    if (!Platform.isWindows) return;
    Pointer<Uint16> body = nullptr;
    Pointer<Uint16> title = nullptr;
    try {
      final box = DynamicLibrary.open('user32.dll')
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Pointer<Uint16>,
              Pointer<Uint16>,
              Uint32,
            ),
            int Function(Pointer<Void>, Pointer<Uint16>, Pointer<Uint16>, int)
          >('MessageBoxW');
      body = _wide(message);
      title = _wide('MoonRoad');
      box(nullptr, body, title, 0x10030);
    } catch (_) {
      stderr.writeln(message);
    } finally {
      if (body != nullptr) _free(body.cast<Void>());
      if (title != nullptr) _free(title.cast<Void>());
    }
  }
}
