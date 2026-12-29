/* Win32 console, C11. All device state and WinRT waits live on the MTA main
 * thread. The WinRT callbacks only signal it and hand off deferred requests. */
#include "ble_abi.h"
#include "../console.h"

#include <stdio.h>
#include <string.h>
#include <wchar.h>

#define GATT L"Windows.Devices.Bluetooth.GenericAttributeProfile."
#define WIDE_(s) L##s
#define WIDE(s) WIDE_(s)
#define UUID_STRING(s) L"{" WIDE(s) L"}"
#define RT_OUT(p) ((void **)&(p))
#define TRY(call) do { hr = (call); if (FAILED(hr)) goto done; } while (0)

enum { PROP_NOTIFY = 16, PROP_WRITE = 8, WRITE_WITH_RESPONSE = 0,
       AD_STARTED = 2, AD_ABORTED = 3, AD_PARTIAL = 4, AD_STOPPED = 1 };

static void release(void *object)
{
    IUnknown *p = (IUnknown *)object;
    if (p) p->lpVtbl->Release(p);
}

static HRESULT query(void *object, const GUID *iid, void **out)
{
    IUnknown *p = (IUnknown *)object;
    return p ? p->lpVtbl->QueryInterface(p, iid, out) : E_POINTER;
}

static HRESULT activate(const wchar_t *name, bool factory, const GUID *iid, void **out)
{
    HSTRING type = NULL;
    IInspectable *instance = NULL;
    HRESULT hr = WindowsCreateString(name, (UINT32)wcslen(name), &type);
    if (FAILED(hr)) return hr;
    if (factory) hr = RoGetActivationFactory(type, iid, out);
    else {
        hr = RoActivateInstance(type, &instance);
        if (SUCCEEDED(hr)) hr = query(instance, iid, out);
        release(instance);
    }
    WindowsDeleteString(type);
    return hr;
}

/* Consume one IAsyncOperation<T>. Only used with reference-type results.
 * Never wait on a WinRT callback thread. Bound waits even if a driver stalls. */
static HRESULT finish(RtOperation **operation, void **result, DWORD timeout_ms)
{
    RtOperation *op = *operation;
    RtAsyncInfo *info = NULL;
    HRESULT hr, error = E_FAIL;
    ULONGLONG start = GetTickCount64();
    *operation = NULL;
    *result = NULL;
    TRY(query(op, &iidAsyncInfo, RT_OUT(info)));
    for (;;) {
        INT32 status;
        TRY(info->v->Status(info, &status));
        if (status == 1) {
            TRY(op->v->GetResults(op, result));
            if (!*result) hr = HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
            break;
        }
        if (status == 2) { hr = HRESULT_FROM_WIN32(ERROR_CANCELLED); break; }
        if (status == 3) {
            TRY(info->v->ErrorCode(info, &error));
            hr = FAILED(error) ? error : E_FAIL;
            break;
        }
        if (GetTickCount64() - start >= timeout_ms) {
            info->v->Cancel(info);
            hr = HRESULT_FROM_WIN32(ERROR_TIMEOUT);
            break;
        }
        Sleep(5);
    }
done:
    release(info);
    release(op);
    return hr;
}

static HRESULT check_adapter(void)
{
    RtBluetoothAdapterStatics *factory = NULL;
    RtBluetoothAdapter *adapter = NULL;
    RtOperation *op = NULL;
    RtRadio *radio = NULL;
    BYTE le = 0, peripheral = 0;
    INT32 state = 0;
    HRESULT hr;
    TRY(activate(L"Windows.Devices.Bluetooth.BluetoothAdapter", true,
                 &iidBluetoothAdapterStatics, RT_OUT(factory)));
    TRY(factory->v->GetDefaultAsync(factory, RT_OUT(op)));
    hr = finish(&op, RT_OUT(adapter), 8000);
    if (FAILED(hr)) {
        puts("无法取得默认蓝牙适配器。请检查 Windows 蓝牙设置和驱动。");
        goto done;
    }
    TRY(adapter->v->IsLowEnergySupported(adapter, &le));
    TRY(adapter->v->IsPeripheralRoleSupported(adapter, &peripheral));
    printf("BLE %s    Peripheral %s\n", le ? "YES" : "NO", peripheral ? "YES" : "NO");
    if (!le || !peripheral) {
        puts("默认适配器不支持 BLE 外设模式。可选 2 离线试跑。");
        hr = HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
        goto done;
    }
    /* A policy can block the radio query while GATT itself is available. */
    if (SUCCEEDED(adapter->v->GetRadioAsync(adapter, RT_OUT(op))) &&
        SUCCEEDED(finish(&op, RT_OUT(radio), 5000)) &&
        SUCCEEDED(radio->v->State(radio, &state)) && state != 0) {
        if (state != 1) {
            puts("蓝牙已关闭或被禁用。请先在 Windows 中开启蓝牙。");
            hr = HRESULT_FROM_WIN32(ERROR_NOT_READY);
            goto done;
        }
        puts("Radio ON");
    } else puts("无法读取蓝牙开关状态，请在 Windows 设置中确认已开启。");
    hr = S_OK;
done:
    release(op);
    release(radio);
    release(adapter);
    release(factory);
    return hr;
}

static HRESULT create_provider(RtGattServiceProvider **out)
{
    RtGattServiceProviderStatics *factory = NULL;
    RtGattServiceProviderResult *result = NULL;
    RtOperation *op = NULL;
    INT32 error;
    GUID id;
    HRESULT hr;
    TRY(CLSIDFromString(UUID_STRING(METER_SERVICE_UUID), &id));
    TRY(activate(GATT L"GattServiceProvider", true, &iidGattServiceProviderStatics, RT_OUT(factory)));
    TRY(factory->v->CreateAsync(factory, id, RT_OUT(op)));
    TRY(finish(&op, RT_OUT(result), 10000));
    TRY(result->v->Error(result, &error));
    if (error) {
        printf("创建 GATT 服务失败  BluetoothError %d\n", (int)error);
        hr = E_FAIL;
        goto done;
    }
    TRY(result->v->ServiceProvider(result, (void **)out));
    if (!*out) hr = E_UNEXPECTED;
done:
    release(op);
    release(result);
    release(factory);
    return hr;
}

static HRESULT add_characteristic(RtGattLocalService *service, const wchar_t *uuid,
                                  UINT32 props, RtGattLocalCharacteristic **out)
{
    RtGattLocalCharacteristicParameters *params = NULL;
    RtGattLocalCharacteristicResult *result = NULL;
    RtOperation *op = NULL;
    INT32 error;
    GUID id;
    HRESULT hr;
    TRY(CLSIDFromString(uuid, &id));
    TRY(activate(GATT L"GattLocalCharacteristicParameters", false,
                 &iidGattLocalCharacteristicParameters, RT_OUT(params)));
    TRY(params->v->SetCharacteristicProperties(params, props));
    if (props == PROP_WRITE) TRY(params->v->SetWriteProtectionLevel(params, 0)); /* Plain, demo only. */
    TRY(service->v->CreateCharacteristicAsync(service, id, params, RT_OUT(op)));
    TRY(finish(&op, RT_OUT(result), 8000));
    TRY(result->v->Error(result, &error));
    if (error) {
        printf("创建特征失败  BluetoothError %d\n", (int)error);
        hr = E_FAIL;
        goto done;
    }
    TRY(result->v->Characteristic(result, (void **)out));
    if (!*out) hr = E_UNEXPECTED;
done:
    release(op);
    release(result);
    release(params);
    return hr;
}

static HRESULT start_advertising(RtGattServiceProvider *provider)
{
    RtGattServiceProviderAdvertisingParameters *params = NULL;
    HRESULT hr;
    TRY(activate(GATT L"GattServiceProviderAdvertisingParameters", false,
                 &iidGattServiceProviderAdvertisingParameters, RT_OUT(params)));
    TRY(params->v->SetIsConnectable(params, 1));
    TRY(params->v->SetIsDiscoverable(params, 1));
    TRY(provider->v->StartAdvertisingWithParameters(provider, params));
done:
    release(params);
    return hr;
}

static HRESULT client_count(RtGattLocalCharacteristic *reader, UINT32 *count)
{
    RtVectorView *clients = NULL;
    HRESULT hr;
    TRY(reader->v->SubscribedClients(reader, RT_OUT(clients)));
    TRY(clients->v->Size(clients, count));
done:
    release(clients);
    return hr;
}

static HRESULT send_frame(RtGattLocalCharacteristic *reader, RtBufferFactory *factory,
                          const uint8_t frame[METER_FRAME_SIZE])
{
    RtBuffer *buffer = NULL;
    ByteAccess *access = NULL;
    RtOperation *op = NULL;
    RtVectorView *results = NULL;
    BYTE *bytes;
    UINT32 n;
    HRESULT hr;
    TRY(factory->v->Create(factory, METER_FRAME_SIZE, RT_OUT(buffer)));
    TRY(buffer->v->SetLength(buffer, METER_FRAME_SIZE));
    TRY(query(buffer, &iidBufferByteAccess, RT_OUT(access)));
    TRY(access->v->Buffer(access, &bytes));
    memcpy(bytes, frame, METER_FRAME_SIZE);
    TRY(reader->v->NotifyValueAsync(reader, buffer, RT_OUT(op)));
    TRY(finish(&op, RT_OUT(results), 1000));
    TRY(results->v->Size(results, &n));
    if (!n) { hr = S_FALSE; goto done; }
    bool delivered = false;
    for (UINT32 i = 0; i < n; ++i) {
        RtGattClientNotificationResult *item = NULL;
        INT32 status = 0;
        TRY(results->v->GetAt(results, i, RT_OUT(item)));
        hr = item->v->Status(item, &status);
        release(item);
        if (FAILED(hr)) goto done;
        if (status == 0) delivered = true;
        else printf("通知未送达  GattCommunicationStatus %d\n", (int)status);
    }
    if (delivered) log_frame(frame);
done:
    release(results);
    release(op);
    release(access);
    release(buffer);
    return hr;
}

/* One iPhone normally has only one outstanding write with response.
 * Keep a bounded FIFO for overlapping callbacks, with no client-sized allocations. */
typedef struct {
    RtDeferral *deferral;
    RtOperation *op;
} Pending;

static SRWLOCK lock = SRWLOCK_INIT;
static HANDLE wake;
static volatile LONG stopping;
static Pending queue[8];
static unsigned head, queued;
static bool clients_changed;

static void complete(Pending item)
{
    release(item.op);
    if (item.deferral) {
        item.deferral->v->Complete(item.deferral);
        release(item.deferral);
    }
}

static bool pop(Pending *item)
{
    AcquireSRWLockExclusive(&lock);
    bool any = queued != 0;
    if (any) {
        *item = queue[head];
        head = (head + 1) % ARRAYSIZE(queue);
        --queued;
    }
    ReleaseSRWLockExclusive(&lock);
    return any;
}

static BOOL WINAPI ctrl_handler(DWORD type)
{
    if (type != CTRL_C_EVENT && type != CTRL_BREAK_EVENT) return FALSE;
    InterlockedExchange(&stopping, 1);
    AcquireSRWLockShared(&lock);
    if (wake) SetEvent(wake);
    ReleaseSRWLockShared(&lock);
    return TRUE;
}

/* TypedEventHandler is IUnknown + Invoke. Static delegates have a permanent
 * owner reference. A late callback can never dereference the meter or a closed
 * handle. This console runs one BLE session per process. */
typedef struct Handler Handler;
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(Handler *, REFIID, void **);
    ULONG (STDMETHODCALLTYPE *AddRef)(Handler *);
    ULONG (STDMETHODCALLTYPE *Release)(Handler *);
    HRESULT (STDMETHODCALLTYPE *Invoke)(Handler *, void *, void *);
} HandlerTable;
struct Handler {
    const HandlerTable *v;
    LONG references;
    const GUID *iid;
};

static ULONG STDMETHODCALLTYPE add_ref(Handler *self)
{
    return (ULONG)InterlockedIncrement(&self->references);
}

static ULONG STDMETHODCALLTYPE drop_ref(Handler *self)
{
    return (ULONG)InterlockedDecrement(&self->references);
}

static HRESULT STDMETHODCALLTYPE handler_query(Handler *self, REFIID iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (!IsEqualGUID(iid, &iidUnknown) && !IsEqualGUID(iid, &iidAgile) &&
        !IsEqualGUID(iid, self->iid)) return E_NOINTERFACE;
    *out = self;
    add_ref(self);
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE invoke(Handler *self, void *sender, void *args)
{
    (void)sender;
    Pending item = {0};
    bool writing = self->iid == &iidWriteHandler;
    if (writing) {
        RtGattWriteRequestedEventArgs *event = (RtGattWriteRequestedEventArgs *)args;
        HRESULT hr = event->v->GetDeferral(event, RT_OUT(item.deferral));
        if (SUCCEEDED(hr)) hr = event->v->GetRequestAsync(event, RT_OUT(item.op));
        if (FAILED(hr)) {
            complete(item);
            return hr;
        }
    }
    AcquireSRWLockExclusive(&lock);
    if (wake) {
        if (!writing) clients_changed = true;
        else if (queued < ARRAYSIZE(queue)) {
            queue[(head + queued) % ARRAYSIZE(queue)] = item;
            ++queued;
            item.deferral = NULL;
            item.op = NULL;
        }
        SetEvent(wake);
    }
    ReleaseSRWLockExclusive(&lock);
    complete(item);
    return S_OK;
}

static const HandlerTable callbacks = {handler_query, add_ref, drop_ref, invoke};
static Handler on_subscription = {&callbacks, 1, &iidSubscriptionHandler};
static Handler on_write = {&callbacks, 1, &iidWriteHandler};

static bool handle_write(Pending item, meter_sim *device)
{
    RtGattWriteRequest *request = NULL;
    RtBuffer *buffer = NULL;
    ByteAccess *access = NULL;
    meter_sim candidate = *device;
    UINT32 offset, size;
    INT32 option;
    BYTE *bytes, error;
    HRESULT hr;
    bool changed = false;
    TRY(finish(&item.op, RT_OUT(request), 1000));
    TRY(request->v->Option(request, &option));
    if (option != WRITE_WITH_RESPONSE) goto done;
    TRY(request->v->Offset(request, &offset));
    TRY(request->v->Value(request, RT_OUT(buffer)));
    TRY(buffer->v->Length(buffer, &size));
    if (offset) error = METER_BAD_OFFSET;
    else if (size != METER_CMD_SIZE) error = METER_BAD_LENGTH;
    else {
        TRY(query(buffer, &iidBufferByteAccess, RT_OUT(access)));
        TRY(access->v->Buffer(access, &bytes));
        printf("RX  %02X %02X %02X\n", bytes[0], bytes[1], bytes[2]);
        error = meter_write(&candidate, bytes, size);
    }
    if (error) {
        printf("拒绝设置  ATT 0x%02X\n", error);
        TRY(request->v->RespondWithProtocolError(request, error));
    } else {
        TRY(request->v->Respond(request));
        *device = candidate;
        changed = true;
    }
done:
    if (FAILED(hr)) fprintf(stderr, "写请求失败  0x%08lX\n", (unsigned long)hr);
    release(access);
    release(buffer);
    release(request);
    complete(item);
    return changed;
}

static HRESULT run(RtGattServiceProvider *provider, RtGattLocalCharacteristic *reader,
                   RtBufferFactory *buffers, bool fixed)
{
    meter_sim device;
    meter_init(&device, fixed);
    ULONGLONG start = GetTickCount64(), next = start;
    INT32 last_status = -1;
    UINT32 clients = 0;
    while (!InterlockedCompareExchange(&stopping, 0, 0)) {
        INT32 status;
        HRESULT hr = provider->v->AdvertisementStatus(provider, &status);
        if (FAILED(hr)) return hr;
        if (status == AD_ABORTED || status == AD_STOPPED) {
            printf("Windows 已停止广播  status %d。请检查蓝牙开关、驱动及其他广播程序。\n", (int)status);
            return E_FAIL;
        }
        if (status == 0 && GetTickCount64() - start > 10000) {
            puts("等待广播启动超时。");
            return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        }
        if (status != last_status && (status == AD_STARTED || status == AD_PARTIAL)) {
            puts("广播已启动。请在 iPhone 万用表 App 内搜索附近的万用表。");
            if (status == AD_PARTIAL)
                puts("Windows 广播空间不足，可能缺少服务 UUID。若搜不到，请关闭其他广播程序再试。");
        }
        last_status = status;

        AcquireSRWLockExclusive(&lock);
        bool immediate = clients_changed;
        clients_changed = false;
        ReleaseSRWLockExclusive(&lock);
        Pending item;
        /* Bound work so a stream of writes cannot starve the periodic timer. */
        if (pop(&item) && handle_write(item, &device)) immediate = true;
        UINT32 n;
        hr = client_count(reader, &n);
        if (FAILED(hr)) return hr;
        if (n != clients) {
            clients = n;
            meter_subscribe(&device, n != 0);
            printf("订阅读数的设备数  %u\n", (unsigned)n);
            immediate = true;
        }
        ULONGLONG now = GetTickCount64();
        if (immediate || now >= next) {
            uint8_t frame[METER_FRAME_SIZE];
            if (meter_next(&device, frame)) {
                hr = send_frame(reader, buffers, frame);
                if (FAILED(hr)) fprintf(stderr, "通知失败  0x%08lX\n", (unsigned long)hr);
            }
            next = now + METER_PERIOD_MS;
        }
        AcquireSRWLockShared(&lock);
        bool more = queued != 0;
        ReleaseSRWLockShared(&lock);
        now = GetTickCount64();
        if (!more && next > now && WaitForSingleObject(wake, (DWORD)(next - now)) == WAIT_FAILED)
            return HRESULT_FROM_WIN32(GetLastError());
    }
    return S_OK;
}

int windows_ble(bool check_only, bool fixed, bool read_only)
{
    RtGattServiceProvider *provider = NULL;
    RtGattLocalService *service = NULL;
    RtGattLocalCharacteristic *reader = NULL, *writer = NULL;
    RtBufferFactory *buffers = NULL;
    INT64 sub_token = 0, write_token = 0;
    bool subscribed = false, listening = false, advertising = false, ctrl = false;
    const char *step = "Windows Runtime";
    HRESULT hr = RoInitialize(RO_INIT_MULTITHREADED);
    bool initialized = SUCCEEDED(hr);
    if (!initialized) goto done;

    step = "检查蓝牙适配器";
    TRY(check_adapter());
    if (check_only) {
        puts("默认适配器报告支持 BLE 外设模式。选 1 可实测广播。");
        goto done;
    }
    step = "创建 GATT 服务";
    TRY(create_provider(&provider));
    TRY(provider->v->Service(provider, RT_OUT(service)));
    if (!service) { hr = E_UNEXPECTED; goto done; }
    TRY(activate(L"Windows.Storage.Streams.Buffer", true, &iidBufferFactory, RT_OUT(buffers)));
    step = "注册读数通知";
    TRY(add_characteristic(service, UUID_STRING(METER_NOTIFY_UUID), PROP_NOTIFY, &reader));
    wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!wake) { hr = HRESULT_FROM_WIN32(GetLastError()); goto done; }
    TRY(reader->v->SubscribedClientsChanged(reader, &on_subscription, &sub_token));
    subscribed = true;
    if (!read_only) {
        step = "注册设置写入";
        TRY(add_characteristic(service, UUID_STRING(METER_WRITE_UUID), PROP_WRITE, &writer));
        TRY(writer->v->WriteRequested(writer, &on_write, &write_token));
        listening = true;
    }
    step = "启动蓝牙广播";
    ctrl = SetConsoleCtrlHandler(ctrl_handler, TRUE) != 0;
    if (!ctrl) { hr = HRESULT_FROM_WIN32(GetLastError()); goto done; }
    printf("Service  %s\n", METER_SERVICE_UUID);
    puts(read_only ? "只读模拟。按 Ctrl+C 停止。" :
         "附近设备可读写模拟档位。按 Ctrl+C 停止。");
    TRY(start_advertising(provider));
    advertising = true;
    step = "蓝牙通信";
    hr = run(provider, reader, buffers, fixed);
done:
    if (advertising) provider->v->StopAdvertising(provider);
    if (listening) writer->v->RemoveWriteRequested(writer, write_token);
    if (subscribed) reader->v->RemoveSubscribedClientsChanged(reader, sub_token);
    if (ctrl) SetConsoleCtrlHandler(ctrl_handler, FALSE);
    AcquireSRWLockExclusive(&lock);
    if (wake) CloseHandle(wake);
    wake = NULL;
    ReleaseSRWLockExclusive(&lock);
    Pending leftover;
    while (pop(&leftover)) complete(leftover);
    release(writer);
    release(reader);
    release(buffers);
    release(service);
    release(provider);
    if (initialized) RoUninitialize();
    if (FAILED(hr)) {
        fprintf(stderr, "%s失败  HRESULT 0x%08lX\n", step, (unsigned long)hr);
        if (hr == REGDB_E_CLASSNOTREG || hr == E_NOTIMPL)
            puts("未找到 Windows BLE 接口。请在较新的 Windows 10/11 本机运行。");
        if (hr == E_ACCESSDENIED)
            puts("访问被拒绝。请检查 Windows 蓝牙权限和组织策略。");
        return 1;
    }
    return 0;
}
