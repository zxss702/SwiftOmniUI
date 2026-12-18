// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// WinUI started on the calling thread - its own loop, or embedded in a thread
// with none - the doorbell's post onto the UI thread's queue, and the frames.
// Design: docs/design/platforms/winui/runtime.md#starting

#include "Relay.h"

// A debug tree update needs the same 8 MiB stack budget as the other desktop
// hosts. Keep this on the startup object so every consuming EXE receives it.
#pragma comment(linker, "/STACK:8388608")

#include <atomic>
#include <chrono>
#include <cstdio>
#include <deque>
#include <exception>
#include <io.h>
#include <memory>
#include <mutex>
#include <objbase.h>

#include <winrt/Windows.UI.Xaml.Interop.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.Settings.h>
#include <winrt/Microsoft.UI.Xaml.XamlTypeInfo.h>
#include <winrt/Microsoft.Windows.AppLifecycle.h>
#include <winrt/Microsoft.Windows.ApplicationModel.WindowsAppRuntime.h>
#include <winrt/Windows.ApplicationModel.Activation.h>
#include <winrt/Windows.Storage.h>
#include "SwiftOmniUIWinUIVersion.h"

namespace swiftomniui {
    SwiftOmniUIWinUICallbacks callbacks{};
    bool layoutTraceEnabled = false;

    namespace {
        struct LayoutTraceEntry {
            char kind;
            int64_t id;
            double a, b, c, d;
        };
        constexpr size_t layoutTraceCapacity = 96;
        LayoutTraceEntry layoutTraceRing[layoutTraceCapacity]{};
        size_t layoutTraceWrite = 0;
        size_t layoutTraceCount = 0;
    }

    void traceLayoutEvent(char kind, int64_t id, double a, double b, double c, double d) {
        if (!layoutTraceEnabled) return;
        layoutTraceRing[layoutTraceWrite] = {kind, id, a, b, c, d};
        layoutTraceWrite = (layoutTraceWrite + 1) % layoutTraceCapacity;
        if (layoutTraceCount < layoutTraceCapacity) ++layoutTraceCount;
    }

    void dumpLayoutTrace() {
        if (!layoutTraceEnabled || layoutTraceCount == 0) return;
        std::fprintf(stderr, "SwiftOmniUI WinUI: last %zu layout events:\n", layoutTraceCount);
        size_t start = layoutTraceCount < layoutTraceCapacity ? 0 : layoutTraceWrite;
        for (size_t i = 0; i < layoutTraceCount; ++i) {
            auto const &e = layoutTraceRing[(start + i) % layoutTraceCapacity];
            std::fprintf(stderr, "  [%02zu] %c id=%lld (%.2f, %.2f) -> (%.2f, %.2f)\n",
                         i, e.kind, static_cast<long long>(e.id), e.a, e.b, e.c, e.d);
        }
        std::fflush(stderr);
    }

    namespace {
        winrt::Microsoft::UI::Dispatching::DispatcherQueue queue{nullptr};
        winrt::event_token rendering{};
        winrt::event_token rendered{};
        double lastRenderedTime = 0;
        std::atomic<bool> turnQueued{false};
        bool holding = false;
        bool ownsMessageLoop = false;

        namespace lifecycle = winrt::Microsoft::Windows::AppLifecycle;
        namespace activation = winrt::Windows::ApplicationModel::Activation;

        lifecycle::AppInstance instance{nullptr};
        winrt::event_token activationListener{};
        std::mutex activationLock;
        struct PendingActivation {
            winrt::agile_ref<lifecycle::AppActivationArguments> arguments;
            uint64_t correlation;
        };
        std::deque<PendingActivation> pendingActivations;
        uint64_t nextActivationCorrelation = 0;
        bool activationReady = false;
        bool shuttingDown = false;
        bool windowsAlive = false;
        bool exitQueued = false;
        bool registeredPrimary = false;

        winrt::Microsoft::UI::Dispatching::DispatcherQueue dispatcherQueue() {
            std::lock_guard lock(activationLock);
            return queue;
        }

        /// A storage item's path as the `file:` URL `onOpenURL` hands on - forward slashes past `file:///`.
        std::string fileURL(winrt::hstring const &path) {
            std::wstring text{path.begin(), path.end()};
            for (auto &each : text) if (each == L'\\') each = L'/';
            return "file:///" + winrt::to_string(text);
        }

        void traceActivation(char const *stage, lifecycle::ExtendedActivationKind kind, char const *outcome,
                             uint64_t correlation, HRESULT hresult = S_OK) {
            if (!callbacks.activationTrace) return;
            char line[256];
            auto written = std::snprintf(line, sizeof(line),
                "activation stage=%s kind=%u outcome=%s correlation=%llu hresult=0x%08X",
                stage, static_cast<unsigned>(kind), outcome,
                static_cast<unsigned long long>(correlation), static_cast<unsigned>(hresult));
            if (written <= 0 || static_cast<size_t>(written) >= sizeof(line)) return;
            try { callbacks.activationTrace(line); } catch (...) {}
        }

        void reportActivation(lifecycle::AppActivationArguments const &args, uint64_t correlation) {
            auto kind = args.Kind();
            traceActivation("dispatch", kind, "begin", correlation);
            try {
                if (kind == lifecycle::ExtendedActivationKind::Launch) {
                    if (callbacks.activated) callbacks.activated();
                } else if (kind == lifecycle::ExtendedActivationKind::File && callbacks.urlOpened) {
                    if (auto files = args.Data().try_as<activation::IFileActivatedEventArgs>()) {
                        for (auto const &item : files.Files()) {
                            if (auto storage = item.try_as<winrt::Windows::Storage::IStorageItem>()) {
                                auto text = fileURL(storage.Path());
                                callbacks.urlOpened(text.c_str());
                            }
                        }
                    }
                } else if (kind == lifecycle::ExtendedActivationKind::Protocol && callbacks.urlOpened) {
                    if (auto link = args.Data().try_as<activation::IProtocolActivatedEventArgs>()) {
                        callbacks.urlOpened(winrt::to_string(link.Uri().RawUri().c_str()).c_str());
                    }
                }
                traceActivation("dispatch", kind, "success", correlation);
            } catch (...) {
                auto hresult = winrt::to_hresult();
                traceActivation("dispatch", kind, "failure", correlation, hresult);
                report("reporting an activation");
            }
        }        /// Activation can arrive on an AppLifecycle worker before XAML or the Swift application is ready.
        /// Drain its agile arguments only on the dispatcher, after the primary application's first render.
        void drainActivations() {
            std::deque<PendingActivation> waiting;
            {
                std::lock_guard lock(activationLock);
                if (!activationReady || shuttingDown) return;
                waiting.swap(pendingActivations);
            }
            for (auto const &pending : waiting) reportActivation(pending.arguments.get(), pending.correlation);
            swiftomniui_winui_keep_scene_alive(windowsAlive);
        }

        void receiveActivation(lifecycle::AppActivationArguments const &args) {
            winrt::Microsoft::UI::Dispatching::DispatcherQueue dispatcher{nullptr};
            uint64_t correlation = 0;
            auto kind = args.Kind();
            {
                std::lock_guard lock(activationLock);
                if (shuttingDown) return;
                correlation = ++nextActivationCorrelation;
                pendingActivations.push_back({winrt::agile_ref<lifecycle::AppActivationArguments>(args), correlation});
                if (activationReady) dispatcher = queue;
            }
            traceActivation("received", kind, "success", correlation);
            if (dispatcher) {
                traceActivation("queued", kind, "success", correlation);
                dispatcher.TryEnqueue(guarded("handling application activation", [] { drainActivations(); }));
            } else {
                traceActivation("queued", kind, "waiting", correlation);
            }
        }

        struct RedirectionWait {
            winrt::handle complete{CreateEventW(nullptr, TRUE, FALSE, nullptr)};
            std::mutex lock;
            std::exception_ptr failure;
        };

        /// AppLifecycle redirects asynchronously. Dispatch COM messages while waiting, and also observe the
        /// destination process: it may exit after we found its key but before it acknowledges the request.
        bool redirectActivation(lifecycle::AppInstance const &target, lifecycle::AppActivationArguments const &args) {
            traceActivation("redirect", args.Kind(), "begin", 0);
            winrt::handle process{OpenProcess(SYNCHRONIZE, FALSE, target.ProcessId())};
            if (!process) {
                if (GetLastError() == ERROR_INVALID_PARAMETER) return false;
                winrt::throw_last_error();
            }
            if (WaitForSingleObject(process.get(), 0) == WAIT_OBJECT_0) return false;
            auto waiting = std::make_shared<RedirectionWait>();
            if (!waiting->complete) winrt::throw_last_error();
            auto sent = target.RedirectActivationToAsync(args);
            sent.Completed([waiting](winrt::Windows::Foundation::IAsyncAction const &action,
                                     winrt::Windows::Foundation::AsyncStatus) {
                try { action.GetResults(); }
                catch (...) {
                    std::lock_guard lock(waiting->lock);
                    waiting->failure = std::current_exception();
                }
                SetEvent(waiting->complete.get());
            });
            HANDLE events[]{waiting->complete.get(), process.get()};
            DWORD index = 0;
            auto result = CoWaitForMultipleHandles(COWAIT_DISPATCH_CALLS | COWAIT_DISPATCH_WINDOW_MESSAGES,
                                                   INFINITE, 2, events, &index);
            winrt::check_hresult(result);
            if (index == 1) {
                sent.Cancel();
                return false;
            }
            std::lock_guard lock(waiting->lock);
            if (waiting->failure) std::rethrow_exception(waiting->failure);
            return true;
        }

        winrt::hstring instanceKey(char const *applicationID) {
            if (applicationID && *applicationID) return winrt::to_hstring(applicationID);
            std::wstring path(256, L'\0');
            for (;;) {
                auto length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
                if (!length) winrt::throw_last_error();
                if (length < path.size()) { path.resize(length); return winrt::hstring(path); }
                path.resize(path.size() * 2);
            }
        }

        /// Only the key's owner initializes XAML and the Swift application. Recheck after forwarding so an
        /// instance that unregistered while closing its last window does not swallow the new launch.
        bool selectPrimary(winrt::hstring const &key, lifecycle::AppActivationArguments const &args) {
            for (int attempt = 0; attempt < 3; ++attempt) {
                auto target = lifecycle::AppInstance::FindOrRegisterForKey(key);
                if (!target) continue; // The key can disappear between the SDK's registration and lookup.
                if (target.IsCurrent()) return true;
                AllowSetForegroundWindow(target.ProcessId());
                try {
                    if (!redirectActivation(target, args)) { traceActivation("redirect", args.Kind(), "retry", 0); continue; }
                    traceActivation("redirect", args.Kind(), "success", 0);
                } catch (...) {
                    auto replacement = lifecycle::AppInstance::FindOrRegisterForKey(key);
                    if (!replacement) continue;
                    if (replacement.IsCurrent()) return true;
                    if (replacement.ProcessId() == target.ProcessId()) throw;
                    continue;
                }
                auto current = lifecycle::AppInstance::FindOrRegisterForKey(key);
                if (!current) continue;
                if (current.IsCurrent()) return true;
                if (current.ProcessId() == target.ProcessId()) return false;
            }
            winrt::throw_hresult(HRESULT_FROM_WIN32(ERROR_RETRY));
        }

        void releaseInstance() {
            {
                std::lock_guard lock(activationLock);
                shuttingDown = true;
                activationReady = false;
                pendingActivations.clear();
                queue = nullptr;
            }
            if (instance) {
                if (registeredPrimary) {
                    instance.UnregisterKey();
                    registeredPrimary = false;
                }
                if (activationListener.value) instance.Activated(activationListener);
                activationListener = {};
                instance = nullptr;
            }
        }

        /// The application: WinUI's control resources and their type information, with no XAML file.
        /// Design: docs/design/platforms/winui/runtime.md#an-application-with-no-xaml
        struct SwiftOmniUIApplication : xaml::ApplicationT<SwiftOmniUIApplication, xaml::Markup::IXamlMetadataProvider> {
            explicit SwiftOmniUIApplication(bool embedded) : embedded(embedded) {
                wchar_t trace[2]{};
                if (GetEnvironmentVariableW(L"SWIFTOMNIUI_LAYOUT_TRACE", trace, 2) == 1 && trace[0] == L'1') {
                    layoutTraceEnabled = true;
                    DebugSettings().LayoutCycleTracingLevel(xaml::LayoutCycleTracingLevel::High);
                }
                UnhandledException(guarded("reporting an unhandled XAML exception",
                    [](IInspectable const &, xaml::UnhandledExceptionEventArgs const &args) {
                        std::fprintf(stderr, "SwiftOmniUI WinUI: unhandled XAML exception 0x%08x: %s\n",
                                     static_cast<unsigned>(args.Exception()), winrt::to_string(args.Message()).c_str());
                        dumpLayoutTrace();
                        std::fflush(stderr);
                    }));
            }

            void OnLaunched(xaml::LaunchActivatedEventArgs const &) {
                if (embedded) return;
                ownsMessageLoop = true;
                Resources().MergedDictionaries().Append(controls::XamlControlsResources());
                {
                    std::lock_guard lock(activationLock);
                    queue = winrt::Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
                }
                // The first render may temporarily have no windows. Shutdown becomes eligible only after launch.
                DispatcherShutdownMode(xaml::DispatcherShutdownMode::OnExplicitShutdown);
                callbacks.launched();
                {
                    std::lock_guard lock(activationLock);
                    activationReady = true;
                }
                drainActivations();
            }

            xaml::Markup::IXamlType GetXamlType(winrt::Windows::UI::Xaml::Interop::TypeName const &type) {
                return provider().GetXamlType(type);
            }

            xaml::Markup::IXamlType GetXamlType(winrt::hstring const &name) {
                return provider().GetXamlType(name);
            }

            winrt::com_array<xaml::Markup::XmlnsDefinition> GetXmlnsDefinitions() {
                return provider().GetXmlnsDefinitions();
            }

            /// Made on the first question, as the XAML compiler's own provider is.
            xaml::XamlTypeInfo::XamlControlsXamlMetaDataProvider provider() {
                if (!types) types = xaml::XamlTypeInfo::XamlControlsXamlMetaDataProvider();
                return types;
            }

            bool embedded;
            xaml::XamlTypeInfo::XamlControlsXamlMetaDataProvider types{nullptr};
        };

        /// Loads the Windows App SDK's runtime the application carries, which registers its classes.
        void loadRuntime() {
            auto runtime = LoadLibraryExW(L"Microsoft.WindowsAppRuntime.dll", nullptr, 0);
            if (!runtime) winrt::throw_last_error();
            using EnsureIsLoaded = HRESULT(__stdcall *)();
            auto ensure = reinterpret_cast<EnsureIsLoaded>(GetProcAddress(runtime, "WindowsAppRuntime_EnsureIsLoaded"));
            if (ensure) winrt::check_hresult(ensure());
        }

        /// SwiftPM does not run the SDK's MSBuild compatibility initializer.
        /// Select the pinned servicing behavior before AppLifecycle or XAML can
        /// lock it. The component package versions are intentionally different.
        void configureRuntimeCompatibility() {
            static std::once_flag configured;
            std::call_once(configured, [] {
                namespace runtime = winrt::Microsoft::Windows::ApplicationModel::WindowsAppRuntime;
                runtime::RuntimeCompatibilityOptions options;
                options.PatchLevel1({SWIFTOMNIUI_WINDOWS_APP_SDK_MAJOR, SWIFTOMNIUI_WINDOWS_APP_SDK_MINOR,
                                     SWIFTOMNIUI_WINDOWS_APP_SDK_PATCH});
                options.Apply();
            });
        }

        /// These stable 2.x optimizations are opt-in, and process-wide. Both
        /// startup paths configure them before constructing any XAML objects;
        /// Application.Start/WindowsXamlManager then lock the selections.
        void configureXaml() {
            static std::once_flag configured;
            std::call_once(configured, [] {
                namespace settings = winrt::Microsoft::UI::Xaml::Settings;
                for (auto change : {settings::XamlChangeId::DefaultStyleOptimizations,
                                    settings::XamlChangeId::IconNoGridOptimization,
                                    settings::XamlChangeId::OptimizeApplyStyles,
                                    settings::XamlChangeId::DeferContextFlyoutInit}) {
                    if (!settings::XamlOptionalChanges::EnableChange(change))
                        throw winrt::hresult_error(E_NOTIMPL, L"The deployed WinUI runtime does not support the pinned XAML optimizations.");
                }
            });
        }

        /// Whether the process was given no handle for the stream: a windowed application started with its output
        /// left where it was.
        bool unhanded(DWORD stream) {
            auto handle = GetStdHandle(stream);
            return handle == nullptr || handle == INVALID_HANDLE_VALUE;
        }

        /// A windowed application started from a console writes to that console - a terminal, the editor's task -
        /// where its output was not sent elsewhere; started by itself it has none, and opens none.
        /// Design: docs/design/platforms/winui/runtime.md#a-windowed-application
        void writeToTheStartingConsole() {
            bool out = unhanded(STD_OUTPUT_HANDLE), err = unhanded(STD_ERROR_HANDLE);
            if (!(out || err) || !AttachConsole(ATTACH_PARENT_PROCESS)) return;

            FILE *reopened = nullptr;
            if (out && freopen_s(&reopened, "CONOUT$", "w", stdout) == 0) _dup2(_fileno(stdout), 1);
            if (err && freopen_s(&reopened, "CONOUT$", "w", stderr) == 0) _dup2(_fileno(stderr), 2);
        }
    }
}

namespace swiftomniui {
    void post(void (*work)()) {
        try {
            if (auto dispatcher = dispatcherQueue()) {
                dispatcher.TryEnqueue(guarded("handling TryEnqueue", [work] { work(); }));
            }
        } catch (...) {
            report("posting work to the UI thread");
        }
    }

    void runOnUIThread(std::function<void()> work) {
        try {
            if (auto dispatcher = dispatcherQueue()) {
                dispatcher.TryEnqueue(guarded("handling TryEnqueue", [work = std::move(work)] { work(); }));
            }
        } catch (...) {
            report("handing work to the UI thread");
        }
    }
}

using namespace swiftomniui;

extern "C" int32_t swiftomniui_winui_run(SwiftOmniUIWinUICallbacks const *given) {
    return swiftomniui_winui_run_single_instance(given, nullptr);
}

extern "C" int32_t swiftomniui_winui_run_single_instance(
    SwiftOmniUIWinUICallbacks const *given, char const *applicationID
) {
    callbacks = *given;
    writeToTheStartingConsole();
    try {
        loadRuntime();
        winrt::init_apartment(winrt::apartment_type::single_threaded);
        configureRuntimeCompatibility();
        {
            std::lock_guard lock(activationLock);
            shuttingDown = false;
            activationReady = false;
            pendingActivations.clear();
        }
        windowsAlive = false;
        exitQueued = false;
        registeredPrimary = false;
        instance = lifecycle::AppInstance::GetCurrent();
        auto args = instance.GetActivatedEventArgs();
        // Subscribe before publishing the key: another launch can redirect as soon as registration succeeds.
        activationListener = instance.Activated(guarded("receiving application activation",
            [](IInspectable const &, lifecycle::AppActivationArguments const &args) { receiveActivation(args); }));
        if (!selectPrimary(instanceKey(applicationID), args)) {
            releaseInstance();
            return 0;
        }
        registeredPrimary = true;
        receiveActivation(args);
        configureXaml();
        xaml::Application::Start([](auto &&) { winrt::make<SwiftOmniUIApplication>(false); });
        releaseInstance();
        ownsMessageLoop = false;
        return 0;
    } catch (...) {
        auto failure = report("starting WinUI");
        try { releaseInstance(); } catch (...) { report("releasing the application instance"); }
        ownsMessageLoop = false;
        return failure;
    }
}

extern "C" int32_t swiftomniui_winui_embed(SwiftOmniUIWinUICallbacks const *given) {
    callbacks = *given;
    try {
        static bool embedded = false;
        if (embedded) return 0;
        loadRuntime();
        winrt::init_apartment(winrt::apartment_type::single_threaded);
        configureRuntimeCompatibility();
        configureXaml();
        // The thread's WinUI itself: destroyed as the process exits, in the reverse of the order it stood up in,
        // which is WinUI's own shutdown - kept past it, the process ends in an access violation.
        static auto controller = winrt::Microsoft::UI::Dispatching::DispatcherQueueController::CreateOnCurrentThread();
        // The application first: InitializeForCurrentThread takes its type information, and calls its OnLaunched.
        static auto application = winrt::make<SwiftOmniUIApplication>(true);
        static auto manager = xaml::Hosting::WindowsXamlManager::InitializeForCurrentThread();
        application.Resources().MergedDictionaries().Append(controls::XamlControlsResources());
        {
            std::lock_guard lock(activationLock);
            queue = controller.DispatcherQueue();
        }
        embedded = true;
        return 0;
    } catch (...) {
        return report("embedding WinUI");
    }
}

extern "C" void swiftomniui_winui_pump(double seconds) {
    try {
        auto until = std::chrono::steady_clock::now() + std::chrono::duration<double>(seconds);
        MSG message;
        do {
            while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
                TranslateMessage(&message);
                DispatchMessageW(&message);
                if (std::chrono::steady_clock::now() >= until) break;
            }
            if (std::chrono::steady_clock::now() >= until) break;
            MsgWaitForMultipleObjects(0, nullptr, FALSE, 5, QS_ALLINPUT);
        } while (std::chrono::steady_clock::now() < until);
    } catch (...) {
        report("running the thread's messages");
    }
}

extern "C" void swiftomniui_winui_post_turn(void) {
    // Core wakeups can arrive again while the UI is still busy with the same
    // batch of state writes. One queued turn drains all pending Core work.
    if (turnQueued.exchange(true)) return;
    try {
        if (auto dispatcher = dispatcherQueue()) {
            if (dispatcher.TryEnqueue(guarded("handling TryEnqueue", [] {
                // Re-arm before draining: writes during this turn must be able
                // to schedule its successor, including deferred layout work.
                turnQueued.store(false);
                callbacks.turn();
            }))) return;
        }
    } catch (...) {
        turnQueued.store(false);
        report("posting a turn");
        return;
    }
    turnQueued.store(false);
}

extern "C" bool swiftomniui_winui_post_metadata(void (*work)(void)) {
    try {
        if (auto dispatcher = dispatcherQueue()) {
            return dispatcher.TryEnqueue(winrt::Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                guarded("reading passive layout metadata", [work] { work(); }));
        }
    } catch (...) { report("posting passive layout metadata"); }
    return false;
}

extern "C" void swiftomniui_winui_keep_scene_alive(bool alive) {
    if (!ownsMessageLoop) return;
    try {
        windowsAlive = alive;
        auto application = xaml::Application::Current();
        application.DispatcherShutdownMode(xaml::DispatcherShutdownMode::OnExplicitShutdown);
        {
            std::lock_guard lock(activationLock);
            if (alive || !activationReady || shuttingDown || exitQueued) return;
        }
        exitQueued = true;
        auto dispatcher = dispatcherQueue();
        auto accepted = dispatcher && dispatcher.TryEnqueue(winrt::Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
            guarded("ending the application after its last window", [] {
                exitQueued = false;
                {
                    std::lock_guard lock(activationLock);
                    if (windowsAlive || !pendingActivations.empty() || shuttingDown) return;
                    // An activation rejected as shutting down must observe the key already released.
                    // Otherwise its sender could still find this process and lose the new launch.
                    if (instance && registeredPrimary) {
                        try {
                            instance.UnregisterKey();
                            registeredPrimary = false;
                        } catch (...) {
                            // Still exit when releasing the key fails; process termination also releases it.
                            report("releasing the application instance key");
                        }
                    }
                    shuttingDown = true;
                }
                xaml::Application::Current().Exit();
            }));
        if (!accepted) exitQueued = false;
    } catch (...) {
        report("updating the application's window lifetime");
    }
}

extern "C" void swiftomniui_winui_hold_frames(bool hold) {
    if (hold == holding) return;
    try {
        if (hold) {
            rendered = xaml::Media::CompositionTarget::Rendered(
                [](winrt::Windows::Foundation::IInspectable const &, xaml::Media::RenderedEventArgs const &) {
                    LARGE_INTEGER count{}, frequency{};
                    QueryPerformanceCounter(&count);
                    QueryPerformanceFrequency(&frequency);
                    lastRenderedTime = static_cast<double>(count.QuadPart) * 1000.0 / frequency.QuadPart;
                });
            rendering = xaml::Media::CompositionTarget::Rendering(
                [](winrt::Windows::Foundation::IInspectable const &, winrt::Windows::Foundation::IInspectable const &args) {
                    auto time = args.as<xaml::Media::RenderingEventArgs>().RenderingTime();
                    callbacks.frame(static_cast<double>(time.count()) / 10000.0);
                });
        } else {
            xaml::Media::CompositionTarget::Rendering(rendering);
            xaml::Media::CompositionTarget::Rendered(rendered);
        }
        // Held only once WinUI took it: a subscription that failed is asked for again at the next hold.
        holding = hold;
    } catch (...) {
        if (hold) xaml::Media::CompositionTarget::Rendered(rendered);
        report("holding the frames");
    }
}

extern "C" double swiftomniui_winui_last_rendered_time(void) {
    return lastRenderedTime;
}

extern "C" bool swiftomniui_winui_holds_frames(void) {
    try {
        return holding;
    } catch (...) {
        report("reading whether frames are held");
        return false;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_retain(SwiftOmniUIObjectRef object) {
    try {
        if (object) reinterpret_cast<::IUnknown *>(object)->AddRef();
        return object;
    } catch (...) {
        report("holding an object");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_release(SwiftOmniUIObjectRef object) {
    try {
        if (object) reinterpret_cast<::IUnknown *>(object)->Release();
    } catch (...) {
        report("letting go of an object");
    }
}
