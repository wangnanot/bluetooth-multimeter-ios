#ifndef METER_BLE_ABI_H
#define METER_BLE_ABI_H

/* Minimal C view of the WinRT ABI used by this console example.
 * Method order and IIDs follow Microsoft's Windows SDK metadata
 * (Windows.Devices.Bluetooth[.GenericAttributeProfile], Windows.Devices.Radios,
 * Windows.Storage.Streams and Windows.Foundation). The SDK C projections for
 * the complete GATT namespace are not required by the cross-compiler.
 * https://github.com/microsoft/win32metadata/tree/main/generation/WinSDK/RecompiledIdlHeaders/winrt
 * SKIP keeps the slot of a method we never call. All object outputs are COM
 * references. WinRT boolean is one byte. A GUID argument is passed by value.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <roapi.h>
#include <winstring.h>
#include <objbase.h>

#define METHOD(name) HRESULT (STDMETHODCALLTYPE *name)
#define SKIP(name) void (STDMETHODCALLTYPE *unused_##name)(void)
#define RT_INTERFACE(name, ...) \
    typedef struct { \
        const struct Rt##name##Vtable { \
            void (STDMETHODCALLTYPE *inspectable[6])(void); \
            __VA_ARGS__ \
        } *v; \
    } Rt##name

static const GUID iidBluetoothAdapterStatics =
    {0x8b02fb6a, 0xac4c, 0x4741, {0x86, 0x61, 0x8e, 0xab, 0x7d, 0x17, 0xea, 0x9f}};
static const GUID iidBufferFactory =
    {0x71af914d, 0xc10f, 0x484b, {0xbc, 0x50, 0x14, 0xbc, 0x62, 0x3b, 0x3a, 0x27}};
static const GUID iidGattServiceProviderStatics =
    {0x31794063, 0x5256, 0x4054, {0xa4, 0xf4, 0x7b, 0xbe, 0x77, 0x55, 0xa5, 0x7e}};
static const GUID iidGattServiceProviderAdvertisingParameters =
    {0xe2ce31ab, 0x6315, 0x4c22, {0x9b, 0xd7, 0x78, 0x1d, 0xbc, 0x3d, 0x8d, 0x82}};
static const GUID iidGattLocalCharacteristicParameters =
    {0xfaf73db4, 0x4cff, 0x44c7, {0x84, 0x45, 0x04, 0x0e, 0x6e, 0xad, 0x00, 0x63}};
static const GUID iidAsyncInfo =
    {0x00000036, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const GUID iidBufferByteAccess =
    {0x905a0fef, 0xbc53, 0x11df, {0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda}};
static const GUID iidUnknown =
    {0x00000000, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const GUID iidAgile =
    {0x94ea2b94, 0xe9cc, 0x49e0, {0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90}};
static const GUID iidSubscriptionHandler =
    {0x8087acd6, 0xaed7, 0x53eb, {0x9b, 0x23, 0x48, 0x08, 0xbb, 0x91, 0x0c, 0x17}};
static const GUID iidWriteHandler =
    {0xed61a2fb, 0x7d2a, 0x5ba3, {0x8e, 0xbf, 0x8a, 0xd8, 0x78, 0xe5, 0x39, 0xa9}};

RT_INTERFACE(BluetoothAdapterStatics,
    SKIP(GetDeviceSelector);
    SKIP(FromIdAsync);
    METHOD(GetDefaultAsync)(void *, void **);
);

RT_INTERFACE(BluetoothAdapter,
    SKIP(DeviceId);
    SKIP(BluetoothAddress);
    SKIP(IsClassicSupported);
    METHOD(IsLowEnergySupported)(void *, BYTE *);
    METHOD(IsPeripheralRoleSupported)(void *, BYTE *);
    SKIP(IsCentralRoleSupported);
    SKIP(IsAdvertisementOffloadSupported);
    METHOD(GetRadioAsync)(void *, void **);
);

RT_INTERFACE(Radio,
    SKIP(SetStateAsync);
    SKIP(StateChanged);
    SKIP(RemoveStateChanged);
    METHOD(State)(void *, INT32 *);
);

RT_INTERFACE(BufferFactory,
    METHOD(Create)(void *, UINT32, void **);
);

RT_INTERFACE(Buffer,
    SKIP(Capacity);
    METHOD(Length)(void *, UINT32 *);
    METHOD(SetLength)(void *, UINT32);
);

RT_INTERFACE(GattServiceProviderStatics,
    METHOD(CreateAsync)(void *, GUID, void **);
);

RT_INTERFACE(GattServiceProviderResult,
    METHOD(Error)(void *, INT32 *);
    METHOD(ServiceProvider)(void *, void **);
);

RT_INTERFACE(GattServiceProvider,
    METHOD(Service)(void *, void **);
    METHOD(AdvertisementStatus)(void *, INT32 *);
    SKIP(AdvertisementStatusChanged);
    SKIP(RemoveAdvertisementStatusChanged);
    SKIP(StartAdvertising);
    METHOD(StartAdvertisingWithParameters)(void *, void *);
    METHOD(StopAdvertising)(void *);
);

RT_INTERFACE(GattServiceProviderAdvertisingParameters,
    METHOD(SetIsConnectable)(void *, BYTE);
    SKIP(IsConnectable);
    METHOD(SetIsDiscoverable)(void *, BYTE);
);

RT_INTERFACE(GattLocalService,
    SKIP(Uuid);
    METHOD(CreateCharacteristicAsync)(void *, GUID, void *, void **);
);

RT_INTERFACE(GattLocalCharacteristicParameters,
    SKIP(SetStaticValue);
    SKIP(StaticValue);
    METHOD(SetCharacteristicProperties)(void *, UINT32);
    SKIP(CharacteristicProperties);
    SKIP(SetReadProtectionLevel);
    SKIP(ReadProtectionLevel);
    METHOD(SetWriteProtectionLevel)(void *, INT32);
);

RT_INTERFACE(GattLocalCharacteristicResult,
    METHOD(Characteristic)(void *, void **);
    METHOD(Error)(void *, INT32 *);
);

RT_INTERFACE(GattLocalCharacteristic,
    SKIP(Uuid);
    SKIP(StaticValue);
    SKIP(CharacteristicProperties);
    SKIP(ReadProtectionLevel);
    SKIP(WriteProtectionLevel);
    SKIP(CreateDescriptorAsync);
    SKIP(Descriptors);
    SKIP(UserDescription);
    SKIP(PresentationFormats);
    METHOD(SubscribedClients)(void *, void **);
    METHOD(SubscribedClientsChanged)(void *, void *, INT64 *);
    METHOD(RemoveSubscribedClientsChanged)(void *, INT64);
    SKIP(ReadRequested);
    SKIP(RemoveReadRequested);
    METHOD(WriteRequested)(void *, void *, INT64 *);
    METHOD(RemoveWriteRequested)(void *, INT64);
    METHOD(NotifyValueAsync)(void *, void *, void **);
);

RT_INTERFACE(GattClientNotificationResult,
    SKIP(SubscribedClient);
    METHOD(Status)(void *, INT32 *);
);

RT_INTERFACE(GattWriteRequestedEventArgs,
    SKIP(Session);
    METHOD(GetDeferral)(void *, void **);
    METHOD(GetRequestAsync)(void *, void **);
);

RT_INTERFACE(GattWriteRequest,
    METHOD(Value)(void *, void **);
    METHOD(Offset)(void *, UINT32 *);
    METHOD(Option)(void *, INT32 *);
    SKIP(State);
    SKIP(StateChanged);
    SKIP(RemoveStateChanged);
    METHOD(Respond)(void *);
    METHOD(RespondWithProtocolError)(void *, BYTE);
);

/* Generic interfaces. These instances have only reference-type elements. */
RT_INTERFACE(AsyncInfo,
    SKIP(Id);
    METHOD(Status)(void *, INT32 *);
    METHOD(ErrorCode)(void *, HRESULT *);
    METHOD(Cancel)(void *);
);
RT_INTERFACE(Operation,
    SKIP(SetCompleted);
    SKIP(Completed);
    METHOD(GetResults)(void *, void **);
);
RT_INTERFACE(VectorView,
    METHOD(GetAt)(void *, UINT32, void **);
    METHOD(Size)(void *, UINT32 *);
);
RT_INTERFACE(Deferral,
    METHOD(Complete)(void *);
);

/* IBufferByteAccess is an IUnknown interface, unlike IBuffer. */
typedef struct {
    const struct ByteAccessVtable {
        void (STDMETHODCALLTYPE *unknown[3])(void);
        METHOD(Buffer)(void *, BYTE **);
    } *v;
} ByteAccess;

#undef METHOD
#undef SKIP
#undef RT_INTERFACE
#endif
