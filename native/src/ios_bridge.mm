#include "ios_bridge.h"

#ifdef __APPLE__
#import <AVFoundation/AVFoundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <Foundation/Foundation.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <PhotosUI/PhotosUI.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#endif

using namespace godot;

IOSBridge *IOSBridge::singleton = nullptr;

#ifdef __APPLE__

static NSString *to_nsstring(const String &s) {
	CharString utf8 = s.utf8();
	return [NSString stringWithUTF8String:utf8.get_data() ? utf8.get_data() : ""];
}

static String from_nsstring(NSString *s) {
	if (!s) {
		return String();
	}
	return String::utf8([s UTF8String]);
}

static UIViewController *top_view_controller() {
	UIWindow *window = nil;
	for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
		if (scene.activationState == UISceneActivationStateForegroundActive &&
				[scene isKindOfClass:[UIWindowScene class]]) {
			UIWindowScene *ws = (UIWindowScene *)scene;
			for (UIWindow *w in ws.windows) {
				if (w.isKeyWindow) {
					window = w;
					break;
				}
			}
			if (!window && ws.windows.count > 0) {
				window = ws.windows.firstObject;
			}
			if (window) {
				break;
			}
		}
	}
	if (!window) {
		return nil;
	}
	UIViewController *vc = window.rootViewController;
	while (vc.presentedViewController) {
		vc = vc.presentedViewController;
	}
	return vc;
}

static NSString *save_image_to_temp(UIImage *image) {
	if (!image) {
		return @"";
	}
	NSData *data = UIImageJPEGRepresentation(image, 0.9);
	if (!data) {
		return @"";
	}
	NSString *filename = [NSString stringWithFormat:@"picked_%@.jpg", [[NSUUID UUID] UUIDString]];
	NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:filename];
	BOOL ok = [data writeToFile:path atomically:YES];
	return ok ? path : @"";
}

@interface IOSBridgeDelegate : NSObject <
		UIImagePickerControllerDelegate,
		UINavigationControllerDelegate,
		PHPickerViewControllerDelegate,
		CBCentralManagerDelegate>

@property (nonatomic, assign) IOSBridge *owner;
@property (nonatomic, strong) CBCentralManager *centralManager;
@property (nonatomic, assign) BOOL pendingScan;

@end

@implementation IOSBridgeDelegate

- (instancetype)initWithOwner:(IOSBridge *)owner {
	self = [super init];
	if (self) {
		_owner = owner;
		_pendingScan = NO;
	}
	return self;
}

- (void)ensureBluetooth {
	if (!_centralManager) {
		_centralManager = [[CBCentralManager alloc] initWithDelegate:self queue:dispatch_get_main_queue()];
	}
}

#pragma mark - UIImagePickerControllerDelegate

- (void)imagePickerController:(UIImagePickerController *)picker
		didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
	UIImage *image = info[UIImagePickerControllerOriginalImage];
	NSString *path = save_image_to_temp(image);
	[picker dismissViewControllerAnimated:YES completion:nil];
	if (_owner) {
		_owner->call_deferred("emit_signal", "image_picked", from_nsstring(path));
	}
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
	[picker dismissViewControllerAnimated:YES completion:nil];
	if (_owner) {
		_owner->call_deferred("emit_signal", "image_picked", String(""));
	}
}

#pragma mark - PHPickerViewControllerDelegate

- (void)picker:(PHPickerViewController *)picker
		didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14)) {
	[picker dismissViewControllerAnimated:YES completion:nil];
	if (results.count == 0) {
		if (_owner) {
			_owner->call_deferred("emit_signal", "image_picked", String(""));
		}
		return;
	}
	PHPickerResult *result = results.firstObject;
	NSItemProvider *provider = result.itemProvider;
	if (![provider canLoadObjectOfClass:[UIImage class]]) {
		if (_owner) {
			_owner->call_deferred("emit_signal", "image_picked", String(""));
		}
		return;
	}
	IOSBridge *ownerRef = _owner;
	[provider loadObjectOfClass:[UIImage class]
			  completionHandler:^(__kindof id<NSItemProviderReading> _Nullable object, NSError *_Nullable error) {
				  NSString *path = @"";
				  if ([object isKindOfClass:[UIImage class]] && !error) {
					  path = save_image_to_temp((UIImage *)object);
				  }
				  if (ownerRef) {
					  ownerRef->call_deferred("emit_signal", "image_picked", from_nsstring(path));
				  }
			  }];
}

#pragma mark - CBCentralManagerDelegate

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
	if (central.state == CBManagerStatePoweredOn && _pendingScan) {
		_pendingScan = NO;
		[central scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey: @NO}];
	}
}

- (void)centralManager:(CBCentralManager *)central
		didDiscoverPeripheral:(CBPeripheral *)peripheral
			advertisementData:(NSDictionary<NSString *, id> *)advertisementData
						 RSSI:(NSNumber *)RSSI {
	if (!_owner) {
		return;
	}
	NSString *name = peripheral.name ?: advertisementData[CBAdvertisementDataLocalNameKey] ?: @"";
	NSString *uuid = peripheral.identifier ? peripheral.identifier.UUIDString : @"";
	int64_t rssi = [RSSI longLongValue];
	_owner->call_deferred("emit_signal", "ble_device_found", from_nsstring(name), from_nsstring(uuid), rssi);
}

@end

static IOSBridgeDelegate *get_delegate(void *holder) {
	return (__bridge IOSBridgeDelegate *)holder;
}

static NSString *keychain_service() {
	NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
	return bid ? [bid stringByAppendingString:@".iosbridge"] : @"dev.lirth.godotshell.iosbridge";
}

#endif // __APPLE__

IOSBridge *IOSBridge::get_singleton() {
	return singleton;
}

IOSBridge::IOSBridge() {
	if (singleton == nullptr) {
		singleton = this;
	}
#ifdef __APPLE__
	IOSBridgeDelegate *del = [[IOSBridgeDelegate alloc] initWithOwner:this];
	delegate_holder = (__bridge_retained void *)del;
#endif
}

IOSBridge::~IOSBridge() {
#ifdef __APPLE__
	if (delegate_holder) {
		IOSBridgeDelegate *del = (__bridge_transfer IOSBridgeDelegate *)delegate_holder;
		del.owner = nullptr;
		if (del.centralManager && del.centralManager.isScanning) {
			[del.centralManager stopScan];
		}
		delegate_holder = nullptr;
	}
#endif
	if (singleton == this) {
		singleton = nullptr;
	}
}

void IOSBridge::_bind_methods() {
	// Haptics
	ClassDB::bind_method(D_METHOD("haptic_impact", "style"), &IOSBridge::haptic_impact, DEFVAL(1));
	ClassDB::bind_method(D_METHOD("haptic_notify", "type"), &IOSBridge::haptic_notify, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("haptic_selection"), &IOSBridge::haptic_selection);

	// Share
	ClassDB::bind_method(D_METHOD("share_text", "text"), &IOSBridge::share_text);
	ClassDB::bind_method(D_METHOD("share_url", "url"), &IOSBridge::share_url);

	// Biometrics
	ClassDB::bind_method(D_METHOD("biometric_available"), &IOSBridge::biometric_available);
	ClassDB::bind_method(D_METHOD("authenticate", "reason"), &IOSBridge::authenticate);

	// Notifications
	ClassDB::bind_method(D_METHOD("request_notification_permission"), &IOSBridge::request_notification_permission);
	ClassDB::bind_method(D_METHOD("schedule_notification", "id", "title", "body", "delay_seconds"), &IOSBridge::schedule_notification);
	ClassDB::bind_method(D_METHOD("cancel_notification", "id"), &IOSBridge::cancel_notification);
	ClassDB::bind_method(D_METHOD("cancel_all_notifications"), &IOSBridge::cancel_all_notifications);

	// Keychain
	ClassDB::bind_method(D_METHOD("keychain_set", "key", "value"), &IOSBridge::keychain_set);
	ClassDB::bind_method(D_METHOD("keychain_get", "key"), &IOSBridge::keychain_get);
	ClassDB::bind_method(D_METHOD("keychain_delete", "key"), &IOSBridge::keychain_delete);

	// Camera / Photos
	ClassDB::bind_method(D_METHOD("camera_available"), &IOSBridge::camera_available);
	ClassDB::bind_method(D_METHOD("pick_image", "from_camera"), &IOSBridge::pick_image, DEFVAL(false));

	// Bluetooth
	ClassDB::bind_method(D_METHOD("ble_available"), &IOSBridge::ble_available);
	ClassDB::bind_method(D_METHOD("ble_start_scan"), &IOSBridge::ble_start_scan);
	ClassDB::bind_method(D_METHOD("ble_stop_scan"), &IOSBridge::ble_stop_scan);

	// Signals
	ADD_SIGNAL(MethodInfo("auth_result", PropertyInfo(Variant::BOOL, "success"), PropertyInfo(Variant::STRING, "error")));
	ADD_SIGNAL(MethodInfo("notification_permission", PropertyInfo(Variant::BOOL, "granted")));
	ADD_SIGNAL(MethodInfo("image_picked", PropertyInfo(Variant::STRING, "path")));
	ADD_SIGNAL(MethodInfo("ble_device_found",
			PropertyInfo(Variant::STRING, "name"),
			PropertyInfo(Variant::STRING, "uuid"),
			PropertyInfo(Variant::INT, "rssi")));
}

// --- Haptics ---

void IOSBridge::haptic_impact(int64_t style) {
#ifdef __APPLE__
	dispatch_async(dispatch_get_main_queue(), ^{
		UIImpactFeedbackStyle s = UIImpactFeedbackStyleMedium;
		switch (style) {
			case 0: s = UIImpactFeedbackStyleLight; break;
			case 1: s = UIImpactFeedbackStyleMedium; break;
			case 2: s = UIImpactFeedbackStyleHeavy; break;
			case 3: s = UIImpactFeedbackStyleSoft; break;
			case 4: s = UIImpactFeedbackStyleRigid; break;
			default: s = UIImpactFeedbackStyleMedium; break;
		}
		UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:s];
		[gen prepare];
		[gen impactOccurred];
	});
#endif
}

void IOSBridge::haptic_notify(int64_t type) {
#ifdef __APPLE__
	dispatch_async(dispatch_get_main_queue(), ^{
		UINotificationFeedbackType t = UINotificationFeedbackTypeSuccess;
		switch (type) {
			case 0: t = UINotificationFeedbackTypeSuccess; break;
			case 1: t = UINotificationFeedbackTypeWarning; break;
			case 2: t = UINotificationFeedbackTypeError; break;
			default: t = UINotificationFeedbackTypeSuccess; break;
		}
		UINotificationFeedbackGenerator *gen = [[UINotificationFeedbackGenerator alloc] init];
		[gen prepare];
		[gen notificationOccurred:t];
	});
#endif
}

void IOSBridge::haptic_selection() {
#ifdef __APPLE__
	dispatch_async(dispatch_get_main_queue(), ^{
		UISelectionFeedbackGenerator *gen = [[UISelectionFeedbackGenerator alloc] init];
		[gen prepare];
		[gen selectionChanged];
	});
#endif
}

// --- Share Sheet ---

void IOSBridge::share_text(const String &text) {
#ifdef __APPLE__
	NSString *nsText = to_nsstring(text);
	dispatch_async(dispatch_get_main_queue(), ^{
		UIViewController *vc = top_view_controller();
		if (!vc) {
			return;
		}
		UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[nsText] applicationActivities:nil];
		if (activity.popoverPresentationController) {
			activity.popoverPresentationController.sourceView = vc.view;
			activity.popoverPresentationController.sourceRect = CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height / 2, 1, 1);
		}
		[vc presentViewController:activity animated:YES completion:nil];
	});
#endif
}

void IOSBridge::share_url(const String &url) {
#ifdef __APPLE__
	NSString *nsUrlStr = to_nsstring(url);
	NSURL *nsUrl = [NSURL URLWithString:nsUrlStr];
	if (!nsUrl) {
		share_text(url);
		return;
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		UIViewController *vc = top_view_controller();
		if (!vc) {
			return;
		}
		UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[nsUrl] applicationActivities:nil];
		if (activity.popoverPresentationController) {
			activity.popoverPresentationController.sourceView = vc.view;
			activity.popoverPresentationController.sourceRect = CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height / 2, 1, 1);
		}
		[vc presentViewController:activity animated:YES completion:nil];
	});
#endif
}

// --- Biometrics (Face ID / Touch ID) ---

bool IOSBridge::biometric_available() const {
#ifdef __APPLE__
	LAContext *ctx = [[LAContext alloc] init];
	NSError *error = nil;
	return [ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:&error];
#else
	return false;
#endif
}

void IOSBridge::authenticate(const String &reason) {
#ifdef __APPLE__
	NSString *nsReason = to_nsstring(reason.is_empty() ? String("Подтвердите вход") : reason);
	LAContext *ctx = [[LAContext alloc] init];
	NSError *error = nil;
	if (![ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:&error]) {
		String errMsg = error ? from_nsstring(error.localizedDescription) : String("Biometrics unavailable");
		call_deferred("emit_signal", "auth_result", false, errMsg);
		return;
	}
	IOSBridge *selfPtr = this;
	[ctx evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics
		localizedReason:nsReason
				  reply:^(BOOL success, NSError *_Nullable evalError) {
					  String errMsg = evalError ? from_nsstring(evalError.localizedDescription) : String("");
					  selfPtr->call_deferred("emit_signal", "auth_result", (bool)success, errMsg);
				  }];
#else
	call_deferred("emit_signal", "auth_result", false, String("Unsupported platform"));
#endif
}

// --- Local Notifications ---

void IOSBridge::request_notification_permission() {
#ifdef __APPLE__
	IOSBridge *selfPtr = this;
	UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
	[center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge)
						  completionHandler:^(BOOL granted, NSError *_Nullable error) {
							  selfPtr->call_deferred("emit_signal", "notification_permission", (bool)granted);
						  }];
#else
	call_deferred("emit_signal", "notification_permission", false);
#endif
}

void IOSBridge::schedule_notification(const String &id, const String &title, const String &body, double delay_seconds) {
#ifdef __APPLE__
	NSString *nsId = to_nsstring(id);
	NSString *nsTitle = to_nsstring(title);
	NSString *nsBody = to_nsstring(body);
	double interval = delay_seconds < 1.0 ? 1.0 : delay_seconds;

	UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
	content.title = nsTitle;
	content.body = nsBody;
	content.sound = [UNNotificationSound defaultSound];

	UNTimeIntervalNotificationTrigger *trigger = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:interval repeats:NO];
	UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:nsId content:content trigger:trigger];
	[[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:request withCompletionHandler:nil];
#endif
}

void IOSBridge::cancel_notification(const String &id) {
#ifdef __APPLE__
	NSString *nsId = to_nsstring(id);
	[[UNUserNotificationCenter currentNotificationCenter] removePendingNotificationRequestsWithIdentifiers:@[nsId]];
#endif
}

void IOSBridge::cancel_all_notifications() {
#ifdef __APPLE__
	[[UNUserNotificationCenter currentNotificationCenter] removeAllPendingNotificationRequests];
#endif
}

// --- Keychain ---

bool IOSBridge::keychain_set(const String &key, const String &value) {
#ifdef __APPLE__
	NSString *nsKey = to_nsstring(key);
	NSData *nsVal = [to_nsstring(value) dataUsingEncoding:NSUTF8StringEncoding];
	NSString *svc = keychain_service();

	NSDictionary *query = @{
		(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
		(__bridge id)kSecAttrService: svc,
		(__bridge id)kSecAttrAccount: nsKey,
	};
	SecItemDelete((__bridge CFDictionaryRef)query);

	NSDictionary *attrs = @{
		(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
		(__bridge id)kSecAttrService: svc,
		(__bridge id)kSecAttrAccount: nsKey,
		(__bridge id)kSecValueData: nsVal,
		(__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlock,
	};
	OSStatus status = SecItemAdd((__bridge CFDictionaryRef)attrs, NULL);
	return status == errSecSuccess;
#else
	return false;
#endif
}

String IOSBridge::keychain_get(const String &key) const {
#ifdef __APPLE__
	NSString *nsKey = to_nsstring(key);
	NSString *svc = keychain_service();

	NSDictionary *query = @{
		(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
		(__bridge id)kSecAttrService: svc,
		(__bridge id)kSecAttrAccount: nsKey,
		(__bridge id)kSecReturnData: @YES,
		(__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
	};
	CFTypeRef result = NULL;
	OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
	if (status != errSecSuccess || !result) {
		return String();
	}
	NSData *data = (__bridge_transfer NSData *)result;
	NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	return from_nsstring(str);
#else
	return String();
#endif
}

bool IOSBridge::keychain_delete(const String &key) {
#ifdef __APPLE__
	NSString *nsKey = to_nsstring(key);
	NSString *svc = keychain_service();

	NSDictionary *query = @{
		(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
		(__bridge id)kSecAttrService: svc,
		(__bridge id)kSecAttrAccount: nsKey,
	};
	OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
	return status == errSecSuccess || status == errSecItemNotFound;
#else
	return false;
#endif
}

// --- Camera / Photo Picker ---

bool IOSBridge::camera_available() const {
#ifdef __APPLE__
	return [UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera];
#else
	return false;
#endif
}

void IOSBridge::pick_image(bool from_camera) {
#ifdef __APPLE__
	IOSBridgeDelegate *del = get_delegate(delegate_holder);
	dispatch_async(dispatch_get_main_queue(), ^{
		UIViewController *vc = top_view_controller();
		if (!vc) {
			this->call_deferred("emit_signal", "image_picked", String(""));
			return;
		}
		if (from_camera) {
			if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
				this->call_deferred("emit_signal", "image_picked", String(""));
				return;
			}
			UIImagePickerController *picker = [[UIImagePickerController alloc] init];
			picker.sourceType = UIImagePickerControllerSourceTypeCamera;
			picker.delegate = del;
			[vc presentViewController:picker animated:YES completion:nil];
		} else {
			if (@available(iOS 14, *)) {
				PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
				config.selectionLimit = 1;
				config.filter = [PHPickerFilter imagesFilter];
				PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
				picker.delegate = del;
				[vc presentViewController:picker animated:YES completion:nil];
			} else {
				UIImagePickerController *picker = [[UIImagePickerController alloc] init];
				picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
				picker.delegate = del;
				[vc presentViewController:picker animated:YES completion:nil];
			}
		}
	});
#else
	call_deferred("emit_signal", "image_picked", String(""));
#endif
}

// --- Bluetooth (CoreBluetooth) ---

bool IOSBridge::ble_available() const {
#ifdef __APPLE__
	IOSBridgeDelegate *del = get_delegate(delegate_holder);
	if (!del.centralManager) {
		return true;
	}
	return del.centralManager.state == CBManagerStatePoweredOn;
#else
	return false;
#endif
}

void IOSBridge::ble_start_scan() {
#ifdef __APPLE__
	IOSBridgeDelegate *del = get_delegate(delegate_holder);
	dispatch_async(dispatch_get_main_queue(), ^{
		[del ensureBluetooth];
		if (del.centralManager.state == CBManagerStatePoweredOn) {
			[del.centralManager scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey: @NO}];
		} else {
			del.pendingScan = YES;
		}
	});
#endif
}

void IOSBridge::ble_stop_scan() {
#ifdef __APPLE__
	IOSBridgeDelegate *del = get_delegate(delegate_holder);
	dispatch_async(dispatch_get_main_queue(), ^{
		del.pendingScan = NO;
		if (del.centralManager && del.centralManager.isScanning) {
			[del.centralManager stopScan];
		}
	});
#endif
}
