import QtQuick
import qs.Common

QtObject {
    function check(done) {
        Proc.runCommand(
            "duxHerdrFleet.depCheck",
            ["sh", "-c", "export PATH=\"$HOME/.local/bin:$HOME/.bin:/usr/local/bin:/usr/bin:/bin:$PATH\"; command -v hc >/dev/null 2>&1 && command -v herdr-app >/dev/null 2>&1"],
            (stdout, exitCode) => {
                if (exitCode === 0) {
                    done(null);
                    return;
                }
                done({
                    "title": I18n.trFor("duxHerdrFleet", "herdr-core (hc) and herdr-app are required"),
                    "details": I18n.trFor("duxHerdrFleet", "Dux Herdr Fleet v2.0 is built natively for Herdr Desktop App and herdr-core (`hc`). Legacy `herdr` TUI is no longer used. Install `herdr-core` (`hc`) and `herdr-app`, then re-enable this plugin.")
                });
            }
        );
    }
}
