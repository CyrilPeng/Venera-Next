// Import this file as a source and expand its settings. Both tools use
// fictional data in memory. Re-importing or restarting resets the sample.
class SourceToolsDemo extends ComicSource {
    name = "Source Tools Demo";
    key = "source_tools_demo";
    version = "1.0.0";
    minAppVersion = "1.19.0";
    url = "";

    checkedIn = false;
    speedRun = 0;

    pause = (ms) => new Promise(resolve => setTimeout(resolve, ms));

    checkInData = () => ({
        profile: { name: this.translate("Demo Reader") },
        fields: [
            { label: this.translate("Level"), value: "3" },
            { label: this.translate("Points"), value: this.checkedIn ? "128" : "118" },
            { label: this.translate("Consecutive days"), value: this.checkedIn ? "4" : "3" },
        ],
        calendar: {
            today: "2026-04-16",
            days: [
                { date: "2026-04-12", status: "missed" },
                { date: "2026-04-13", status: "checkedIn" },
                { date: "2026-04-14", status: "checkedIn" },
                { date: "2026-04-15", status: "checkedIn" },
                ...(this.checkedIn ? [{ date: "2026-04-16", status: "checkedIn" }] : []),
            ],
        },
        actions: [{
            id: "checkIn",
            label: this.translate(this.checkedIn ? "Checked in today" : "Check in"),
            enabled: !this.checkedIn,
        }],
    });

    runCheckIn = async () => {
        if (this.checkedIn) return { message: this.translate("Checked in today") };
        await this.pause(450);
        this.checkedIn = true;
        // The app loads the latest account and calendar after this result.
        return { message: this.translate("Check-in recorded") };
    };

    speedData = () => {
        const round = this.speedRun % 2;
        const lines = [
            { label: this.translate("Route A"), speed: round ? 5.4 : 8.2 },
            { label: this.translate("Route B"), speed: round ? 9.1 : 4.7 },
            { label: this.translate("Route C"), speed: 0 },
        ];
        return {
            list: {
                title: this.translate("Speed results"),
                items: lines.sort((a, b) => b.speed - a.speed).map(({ label, speed }) => ({
                    label,
                    value: speed ? `${speed.toFixed(1)} MB/s` : this.translate("Connection failed"),
                })),
            },
            actions: [{ id: "measure", label: this.translate("Run again") }],
        };
    };

    runSpeedTest = async () => {
        await this.pause(650);
        this.speedRun++;
        // An action can also return a complete replacement in one response.
        return { message: this.translate("Measurement finished"), data: this.speedData() };
    };

    get settings() {
        if (APP.supportsSourceTools !== true) {
            return {
                checkIn: {
                    type: "callback",
                    title: "Check-in and account",
                    buttonText: "Check in",
                    callback: async () => UI.showMessage((await this.runCheckIn()).message),
                },
                speed: {
                    type: "callback",
                    title: "Route speed test",
                    buttonText: "Run again",
                    callback: async () => {
                        const { data } = await this.runSpeedTest();
                        const content = data.list.items.map(row => `${row.label}  ${row.value}`).join("\n");
                        UI.showDialog(this.translate("Speed results"), content, []);
                    },
                },
            };
        }
        return {
            checkIn: {
                type: "tool",
                title: "Check-in and account",
                load: this.checkInData,
                onAction: id => {
                    if (id !== "checkIn") throw new Error("Unknown check-in action");
                    return this.runCheckIn();
                },
            },
            speed: {
                type: "tool",
                title: "Route speed test",
                load: this.speedData,
                onAction: id => {
                    if (id !== "measure") throw new Error("Unknown measurement action");
                    return this.runSpeedTest();
                },
            },
        };
    }

    translation = {
        zh_CN: {
            "Check-in and account": "签到与账号",
            "Demo Reader": "示例读者",
            "Level": "等级",
            "Points": "积分",
            "Consecutive days": "连续签到天数",
            "Check in": "签到",
            "Checked in today": "今日已签到",
            "Check-in recorded": "签到成功",
            "Route speed test": "线路测速",
            "Route A": "线路 A",
            "Route B": "线路 B",
            "Route C": "线路 C",
            "Speed results": "测速结果",
            "Connection failed": "连接失败",
            "Run again": "重新测速",
            "Measurement finished": "测速完成",
        },
        zh_TW: {
            "Check-in and account": "簽到與帳號",
            "Demo Reader": "範例讀者",
            "Level": "等級",
            "Points": "點數",
            "Consecutive days": "連續簽到天數",
            "Check in": "簽到",
            "Checked in today": "今天已簽到",
            "Check-in recorded": "簽到成功",
            "Route speed test": "線路測速",
            "Route A": "線路 A",
            "Route B": "線路 B",
            "Route C": "線路 C",
            "Speed results": "測速結果",
            "Connection failed": "連線失敗",
            "Run again": "重新測速",
            "Measurement finished": "測速完成",
        },
    };
}
