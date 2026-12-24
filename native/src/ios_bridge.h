#ifndef IOS_BRIDGE_H
#define IOS_BRIDGE_H

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/string.hpp>

using namespace godot;

class IOSBridge : public Object {
	GDCLASS(IOSBridge, Object);

private:
	static IOSBridge *singleton;
	void *delegate_holder = nullptr;

protected:
	static void _bind_methods();

public:
	static IOSBridge *get_singleton();

	IOSBridge();
	~IOSBridge();

	// Haptics
	void haptic_impact(int64_t style = 1);
	void haptic_notify(int64_t type = 0);
	void haptic_selection();

	// Share Sheet
	void share_text(const String &text);
	void share_url(const String &url);

	// Biometrics (Face ID / Touch ID)
	bool biometric_available() const;
	void authenticate(const String &reason);

	// Local Notifications
	void request_notification_permission();
	void schedule_notification(const String &id, const String &title, const String &body, double delay_seconds);
	void cancel_notification(const String &id);
	void cancel_all_notifications();

	// Keychain
	bool keychain_set(const String &key, const String &value);
	String keychain_get(const String &key) const;
	bool keychain_delete(const String &key);

	// Camera / Photo Picker
	bool camera_available() const;
	void pick_image(bool from_camera);

	// Bluetooth (CoreBluetooth)
	bool ble_available() const;
	void ble_start_scan();
	void ble_stop_scan();
};

#endif // IOS_BRIDGE_H
