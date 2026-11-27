import 'dart:ffi';
import 'dart:io';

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
      final name = _wide(r'Global\NovaLink.Desktop.SingleInstance.8b64fd20');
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
        return 'Не удалось получить блокировку NovaLink (Windows $mutexError). '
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
      job = createJob(nullptr, nullptr);
      if (job == nullptr) {
        return 'Не удалось создать защиту Xray (Windows ${_lastError()}).';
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
            'Запустите NovaLink вне отладчика.';
      }
      _job = job;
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
      windowTitle = _wide('NovaLink');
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
      stderr.writeln('NovaLink: existing window was not found.');
    } catch (_) {
      // Do not start another instance or show a modal dialog on this path.
      stderr.writeln('NovaLink: could not activate the existing window.');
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
      title = _wide('NovaLink');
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
      title = _wide('NovaLink');
      box(nullptr, body, title, 0x10030);
    } catch (_) {
      stderr.writeln(message);
    } finally {
      if (body != nullptr) _free(body.cast<Void>());
      if (title != nullptr) _free(title.cast<Void>());
    }
  }
}
