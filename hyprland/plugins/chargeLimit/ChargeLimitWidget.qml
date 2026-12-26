import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins

PluginComponent {
    id: root

    readonly property int configuredLimit: parseInt("@limit@")
    property int activeLimit: 0
    property bool applying: false
    // TLP refuses fullcharge on battery power. Restoring the limit works without the charger.
    readonly property bool needsCharger: !ccWidgetIsActive && !BatteryService.isPluggedIn

    ccWidgetIcon: ccWidgetIsActive ? "battery_charging_full" : "battery_saver"
    ccWidgetPrimaryText: "Full charge"
    ccWidgetSecondaryText: applying ? "Applying..." : needsCharger ? "Connect the charger" : (activeLimit > 0 ? `Limit ${activeLimit}%` : "Limit unavailable")
    ccWidgetIsActive: activeLimit > configuredLimit

    onCcWidgetToggled: {
        if (applying || needsCharger)
            return;
        applying = true;
        Proc.runCommand("chargeLimit.set", ["@setLimit@", ccWidgetIsActive ? "setcharge" : "fullcharge"], (output, exitCode) => {
            applying = false;
            if (exitCode !== 0)
                ToastService.showError("Failed to change the charge limit", output.trim());
            refresh();
        });
    }

    Component.onCompleted: refresh()

    function refresh() {
        Proc.runCommand("chargeLimit.read", ["@cat@", "/sys/class/power_supply/BAT0/charge_control_end_threshold"], (output, exitCode) => {
            activeLimit = exitCode === 0 ? parseInt(output) : 0;
        });
    }
}
