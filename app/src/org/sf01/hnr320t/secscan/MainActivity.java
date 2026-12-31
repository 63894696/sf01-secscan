package org.sf01.hnr320t.secscan;

import android.app.Activity;
import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.ResolveInfo;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import java.util.Enumeration;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

public class MainActivity extends Activity {

    private static final int OK = 0;
    private static final int WARN = 1;
    private static final int BAD = 2;
    private static final int INFO = 3;

    private static class Finding {
        int level;
        String title;
        String detail;
    }

    private static class WatchItem {
        String pkg;
        String label;
        boolean locationPerms;
        String category;
    }

    private LinearLayout listContainer;
    private TextView summaryView;
    private String rulesSource = "内置规则";
    private String rulesError = null;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(Color.rgb(242, 245, 249));

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int p = dp(16);
        root.setPadding(p, dp(24), p, dp(20));

        // 顶部: 应用图标 + 标题
        LinearLayout hero = new LinearLayout(this);
        hero.setOrientation(LinearLayout.HORIZONTAL);
        hero.setGravity(Gravity.CENTER_VERTICAL);

        ImageView icon = new ImageView(this);
        try {
            icon.setImageBitmap(BitmapFactory.decodeStream(getAssets().open("icon.png")));
        } catch (Throwable ignore) {
        }
        LinearLayout.LayoutParams iconLp = new LinearLayout.LayoutParams(dp(56), dp(56));
        icon.setLayoutParams(iconLp);
        hero.addView(icon);

        LinearLayout titleBox = new LinearLayout(this);
        titleBox.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tbLp = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        tbLp.leftMargin = dp(12);
        titleBox.setLayoutParams(tbLp);

        TextView title = new TextView(this);
        title.setText("手机安全自检");
        title.setTextSize(22);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextColor(Color.rgb(15, 23, 42));
        titleBox.addView(title);

        TextView tag = new TextView(this);
        tag.setText("只读扫描 · 不修改系统");
        tag.setTextSize(12);
        tag.setTextColor(Color.rgb(15, 118, 110));
        LinearLayout.LayoutParams tagLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        tagLp.topMargin = dp(2);
        tag.setLayoutParams(tagLp);
        titleBox.addView(tag);
        hero.addView(titleBox);
        root.addView(hero);

        TextView sub = new TextView(this);
        sub.setText("检查监听器, 无障碍, 桌面, 输入法, 设备管理员, 定位, 危险权限, 监控名单, 追踪器特征与签名. 只读查看当前状态, 应用来源不作为安全判断依据.");
        sub.setTextSize(13);
        sub.setTextColor(Color.rgb(100, 116, 139));
        sub.setLineSpacing(dp(2), 1f);
        LinearLayout.LayoutParams subLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        subLp.topMargin = dp(12);
        sub.setLayoutParams(subLp);
        root.addView(sub);

        Button btn = new Button(this);
        btn.setText("开始扫描");
        btn.setAllCaps(false);
        btn.setTextSize(16);
        btn.setTextColor(Color.WHITE);
        btn.setTypeface(Typeface.DEFAULT_BOLD);
        GradientDrawable btnBg = new GradientDrawable(
                GradientDrawable.Orientation.LEFT_RIGHT,
                new int[]{Color.rgb(15, 118, 110), Color.rgb(29, 78, 216)});
        btnBg.setCornerRadius(dp(14));
        btn.setBackground(btnBg);
        if (Build.VERSION.SDK_INT >= 21) btn.setElevation(dp(2));
        LinearLayout.LayoutParams btnLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(50));
        btnLp.topMargin = dp(16);
        btn.setLayoutParams(btnLp);
        btn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                runScan();
            }
        });
        root.addView(btn);

        summaryView = new TextView(this);
        summaryView.setTextSize(14);
        summaryView.setTypeface(Typeface.DEFAULT_BOLD);
        summaryView.setPadding(dp(14), dp(12), dp(14), dp(12));
        summaryView.setBackground(makeRoundedBg(Color.rgb(239, 246, 255), dp(12), Color.rgb(191, 219, 254)));
        summaryView.setTextColor(Color.rgb(29, 78, 216));
        LinearLayout.LayoutParams sumLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        sumLp.topMargin = dp(14);
        summaryView.setLayoutParams(sumLp);
        root.addView(summaryView);

        listContainer = new LinearLayout(this);
        listContainer.setOrientation(LinearLayout.VERTICAL);
        root.addView(listContainer);

        TextView foot = new TextView(this);
        foot.setText("本应用只读, 不执行修复. 如需禁用应用, 清空监听器, 强停进程, 请到项目仓库下载 PC 侧 adb 工具 tools/fix-adb.sh: https://github.com/63894696/sf01-secscan");
        foot.setTextSize(12);
        foot.setTextColor(Color.rgb(148, 163, 184));
        foot.setLineSpacing(dp(2), 1f);
        LinearLayout.LayoutParams footLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        footLp.topMargin = dp(18);
        foot.setLayoutParams(footLp);
        root.addView(foot);

        scroll.addView(root);
        setContentView(scroll);

        runScan();
    }

    private JSONObject loadRules() {
        rulesSource = "内置规则";
        rulesError = null;
        String extErr = null;
        try {
            File dir = getExternalFilesDir(null);
            if (dir != null) {
                File f = new File(dir, "rules.json");
                if (f.isFile()) {
                    String text = readAll(new FileInputStream(f));
                    JSONObject obj = new JSONObject(text);
                    rulesSource = "外部规则 (应用专属目录 rules.json)";
                    return obj;
                }
            }
        } catch (Throwable t) {
            extErr = t.getMessage() != null ? t.getMessage() : t.getClass().getSimpleName();
        }
        try {
            String text = readAll(getAssets().open("rules.json"));
            JSONObject obj = new JSONObject(text);
            if (extErr != null) {
                rulesError = "外部规则不可用, 已用内置规则: " + extErr;
                rulesSource = "内置规则";
            }
            return obj;
        } catch (Throwable t) {
            rulesError = "内置规则解析失败: " + (t.getMessage() != null ? t.getMessage() : t.getClass().getSimpleName());
            return null;
        }
    }

    private String readAll(InputStream in) throws Exception {
        try {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) bos.write(buf, 0, n);
            return new String(bos.toByteArray(), "UTF-8");
        } finally {
            in.close();
        }
    }

    private String deviceDesc() {
        return Build.BRAND + " " + Build.MODEL + " / Android " + Build.VERSION.RELEASE
                + " (SDK " + Build.VERSION.SDK_INT + ")";
    }

    private JSONObject matchProfile(JSONObject rules) {
        if (rules == null) return null;
        JSONArray profiles = rules.optJSONArray("profiles");
        if (profiles == null) return null;
        for (int i = 0; i < profiles.length(); i++) {
            JSONObject p = profiles.optJSONObject(i);
            if (p == null) continue;
            JSONObject m = p.optJSONObject("match");
            if (m == null) continue;
            if (!fieldMatches(m, "brand", Build.BRAND)) continue;
            if (!fieldMatches(m, "model", Build.MODEL)) continue;
            if (!fieldMatches(m, "release", Build.VERSION.RELEASE)) continue;
            if (!fieldMatches(m, "sdk", String.valueOf(Build.VERSION.SDK_INT))) continue;
            return p;
        }
        return null;
    }

    private boolean fieldMatches(JSONObject m, String key, String value) {
        if (!m.has(key)) return true;
        String expect = m.optString(key, "");
        return expect.equalsIgnoreCase(value == null ? "" : value);
    }

    private boolean scanning = false;

    private void runScan() {
        if (scanning) return;
        scanning = true;
        summaryView.setText("扫描中...");
        summaryView.setTextColor(Color.rgb(29, 78, 216));
        summaryView.setBackground(makeRoundedBg(Color.rgb(239, 246, 255), dp(12), Color.rgb(191, 219, 254)));
        listContainer.removeAllViews();
        new Thread(new Runnable() {
            @Override
            public void run() {
                final List<Finding> findings;
                try {
                    findings = collectFindings();
                } catch (Throwable t) {
                    scanning = false;
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            summaryView.setText("扫描出错");
                        }
                    });
                    return;
                }
                scanning = false;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        show(findings);
                    }
                });
            }
        }).start();
    }

    private List<Finding> collectFindings() {
        final List<Finding> findings = new ArrayList<Finding>();
        final Context ctx = getApplicationContext();
        final PackageManager pm = ctx.getPackageManager();

        JSONObject rules = loadRules();

        // 规则匹配
        JSONObject profile = matchProfile(rules);
        String updated = rules != null ? rules.optString("updated", "") : "";
        String ruleDetail = "设备: " + deviceDesc() + "\n规则来源: " + rulesSource
                + (updated.length() > 0 ? "\n规则日期: " + updated : "");
        if (rules == null) {
            findings.add(f(WARN, "规则文件出错, 仅通用检查", ruleDetail
                    + "\n" + (rulesError != null ? rulesError : "未知错误")));
        } else if (profile == null) {
            findings.add(f(INFO, "设备规则: 通用模式", ruleDetail
                    + "\n未匹配任何厂商规则. 只显示通用检查项(监听器/无障碍/桌面/输入法/设备管理员/定位)."
                    + (rulesError != null ? "\n" + rulesError : "")));
        } else {
            findings.add(f(INFO, "设备规则: " + profile.optString("name", profile.optString("id", "已匹配")),
                    ruleDetail
                    + "\n规则: " + profile.optString("id", "")
                    + (rulesError != null ? "\n" + rulesError : "")));
        }

        // 规则数据: 桌面白名单, 输入法白名单, 关注应用
        List<String[]> homeWl = new ArrayList<String[]>();
        List<String> imeWl = new ArrayList<String>();
        List<WatchItem> watch = new ArrayList<WatchItem>();
        List<String[]> replacements = new ArrayList<String[]>();
        List<String[]> guide = new ArrayList<String[]>();
        if (rules != null) {
            JSONObject common = rules.optJSONObject("common");
            collectHomeWl(common, homeWl);
            collectImeWl(common, imeWl);
            collectReplacements(common, replacements, guide);
            collectHomeWl(profile, homeWl);
            collectImeWl(profile, imeWl);
            JSONObject profileCommon = profile != null ? profile.optJSONObject("common") : null;
            if (profileCommon != null) collectReplacements(profileCommon, replacements, guide);
            if (profile != null) {
                JSONArray arr = profile.optJSONArray("watch");
                if (arr != null) {
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject o = arr.optJSONObject(i);
                        if (o == null) continue;
                        String pkg = o.optString("pkg", "");
                        if (pkg.length() == 0) continue;
                        WatchItem w = new WatchItem();
                        w.pkg = pkg;
                        w.label = o.optString("label", pkg);
                        w.locationPerms = o.optBoolean("locationPerms", false);
                        w.category = o.optString("category", "");
                        watch.add(w);
                    }
                }
            }
        }

        // 1. 通知监听器
        String listeners = getSecure(ctx, "enabled_notification_listeners");
        if (TextUtils.isEmpty(listeners) || "null".equals(listeners)) {
            findings.add(f(OK, "通知监听器", "列表为空, 没有应用在监听通知."));
        } else {
            String[] arr = listeners.split(":");
            StringBuilder sb = new StringBuilder();
            boolean anyRunning = false;
            for (String s : arr) {
                if (s.isEmpty()) continue;
                ComponentName cn = ComponentName.unflattenFromString(s);
                String pkg = cn != null ? cn.getPackageName() : s;
                boolean enabled = isAppEnabled(pm, pkg);
                if (enabled) anyRunning = true;
                sb.append("- ").append(pkg).append(enabled ? " (应用仍启用, 可实际监听)" : " (应用已禁用)").append("\n");
            }
            if (anyRunning) {
                findings.add(f(BAD, "通知监听器存在活跃条目", sb.toString().trim()
                        + "\n\n处理: 在 PC 侧 adb 执行 settings delete secure enabled_notification_listeners"));
            } else {
                findings.add(f(WARN, "通知监听器列表非空(应用已禁用)", sb.toString().trim()
                        + "\n\n系统开机可能写回这些条目; 应用已禁用无法监听. 可执行 adb 清空."));
            }
        }

        // 2. 无障碍服务
        String a11y = getSecure(ctx, "enabled_accessibility_services");
        if (TextUtils.isEmpty(a11y) || "null".equals(a11y)) {
            findings.add(f(OK, "无障碍服务", "未启用任何无障碍服务."));
        } else {
            String[] arr = a11y.split(":");
            StringBuilder sb = new StringBuilder();
            boolean anyRunning = false;
            for (String s : arr) {
                if (s.isEmpty()) continue;
                ComponentName cn = ComponentName.unflattenFromString(s);
                String pkg = cn != null ? cn.getPackageName() : s;
                boolean enabled = isAppEnabled(pm, pkg);
                if (enabled) anyRunning = true;
                sb.append("- ").append(pkg).append(enabled ? " (应用仍启用)" : " (应用已禁用)").append("\n");
            }
            findings.add(f(anyRunning ? BAD : WARN, "无障碍服务已启用",
                    sb.toString().trim() + "\n\n无障碍可读取屏幕和模拟操作, 需重点确认. 可在 adb 清空."));
        }

        // 3. 默认桌面 (白名单来自规则)
        Intent home = new Intent(Intent.ACTION_MAIN);
        home.addCategory(Intent.CATEGORY_HOME);
        ResolveInfo ri = pm.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY);
        String homePkg = (ri != null && ri.activityInfo != null) ? ri.activityInfo.packageName : "未知";
        String[] wlHit = null;
        for (String[] w : homeWl) {
            if (w[0].equals(homePkg)) { wlHit = w; break; }
        }
        boolean homeInWatch = false;
        for (WatchItem w : watch) if (w.pkg.equals(homePkg)) homeInWatch = true;
        if (wlHit != null) {
            findings.add(f(OK, "默认桌面", "当前: " + homePkg + " (" + wlHit[1]
                    + (wlHit[2].length() > 0 ? ", " + wlHit[2] : "") + ")."));
        } else if ("android".equals(homePkg)) {
            String sug = homeWl.isEmpty() ? "规则指定的开源桌面" : homeWl.get(0)[0];
            findings.add(f(WARN, "默认桌面", "未设置默认桌面(系统每次都询问). 建议设为 " + sug + "."));
        } else if (homeInWatch) {
            findings.add(f(BAD, "默认桌面", "当前: " + homePkg + " (在关注应用中). 需重设默认桌面为规则白名单内的桌面."));
        } else {
            findings.add(f(WARN, "默认桌面", "当前: " + homePkg + " (不在规则白名单中)."));
        }

        // 4. 输入法 (白名单来自规则)
        String defIme = getSecure(ctx, "default_input_method");
        String enIme = getSecure(ctx, "enabled_input_methods");
        boolean defOk = false;
        if (defIme != null) {
            String defPkg = defIme.contains("/") ? defIme.substring(0, defIme.indexOf('/')) : defIme;
            defOk = imeWl.contains(defPkg);
        }
        boolean onlyAllowed = true;
        StringBuilder imeSb = new StringBuilder();
        if (!TextUtils.isEmpty(enIme) && !"null".equals(enIme)) {
            for (String s : enIme.split(":")) {
                if (s.isEmpty()) continue;
                String pkg = s.contains("/") ? s.substring(0, s.indexOf('/')) : s;
                boolean ok = imeWl.contains(pkg);
                if (!ok) onlyAllowed = false;
                imeSb.append("- ").append(s).append(ok ? " (保留)" : " (不应启用)").append("\n");
            }
        }
        String imeDetail = "默认: " + (TextUtils.isEmpty(defIme) ? "无" : defIme);
        if (imeSb.length() > 0) imeDetail += "\n已启用:\n" + imeSb.toString().trim();
        if (imeWl.isEmpty()) {
            findings.add(f(INFO, "输入法", imeDetail + "\n规则未配置输入法白名单, 不做判断."));
        } else if (defOk && onlyAllowed) {
            findings.add(f(OK, "输入法", imeDetail));
        } else {
            findings.add(f(WARN, "输入法", imeDetail + "\n\n应只保留规则白名单中的输入法: " + imeWl));
        }

        // 5. 第三方应用检查 (通用, 不依赖厂商规则)
        final String defImePkg = defIme == null ? null
                : (defIme.contains("/") ? defIme.substring(0, defIme.indexOf('/')) : defIme);
        boolean homeWhitelisted = wlHit != null;
        java.util.Set<String> lpPkgs = parsePkgSet(listeners);
        java.util.Set<String> a11yPkgs = parsePkgSet(a11y);
        java.util.Set<String> adminPkgs = new java.util.HashSet<String>();
        DevicePolicyManager dpmForTp = (DevicePolicyManager) ctx.getSystemService(Context.DEVICE_POLICY_SERVICE);
        java.util.List<ComponentName> adminsForTp = dpmForTp != null ? dpmForTp.getActiveAdmins() : null;
        if (adminsForTp != null) {
            for (ComponentName cn : adminsForTp) adminPkgs.add(cn.getPackageName());
        }

        StringBuilder suspSb = new StringBuilder();
        StringBuilder confirmSb = new StringBuilder();
        int thirdTotal = 0;
        int thirdEnabled = 0;
        int suspCount = 0;
        int confirmCount = 0;
        List<ApplicationInfo> installed = pm.getInstalledApplications(0);
        for (ApplicationInfo ai : installed) {
            if ((ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0) continue;
            thirdTotal++;
            if (!ai.enabled) continue;
            thirdEnabled++;
            String pkg = ai.packageName;
            String label = String.valueOf(pm.getApplicationLabel(ai));
            StringBuilder badItems = new StringBuilder();
            StringBuilder confirmItems = new StringBuilder();
            if (lpPkgs.contains(pkg)) appendItem(badItems, "通知监听器已启用");
            if (a11yPkgs.contains(pkg)) appendItem(badItems, "无障碍服务已启用");
            if (adminPkgs.contains(pkg)) appendItem(badItems, "设备管理员");
            if (pkg.equals(homePkg) && !homeWhitelisted) appendItem(badItems, "占用默认桌面");
            if (pkg.equals(defImePkg) && !imeWl.contains(pkg)) appendItem(badItems, "占用默认输入法");
            String perm = locationPerms(ctx, pkg);
            if (!"未授予".equals(perm)) appendItem(confirmItems, "已获位置权限: " + perm);
            if (badItems.length() > 0) {
                suspCount++;
                suspSb.append("- ").append(label).append(" (").append(pkg).append("): ").append(badItems).append("\n");
            } else if (confirmItems.length() > 0) {
                confirmCount++;
                confirmSb.append("- ").append(label).append(" (").append(pkg).append("): ").append(confirmItems).append("\n");
            }
        }
        StringBuilder tpDetail = new StringBuilder();
        tpDetail.append("共 ").append(thirdTotal).append(" 个用户区应用(非系统分区, 含厂商预装), 启用中 ").append(thirdEnabled).append(" 个.");
        if (suspCount > 0) {
            tpDetail.append("\n\n可疑占用(需处理):\n").append(suspSb.toString().trim());
        }
        if (confirmCount > 0) {
            tpDetail.append("\n\n已获定位权限的应用(").append(confirmCount).append(" 个, 需你逐个确认是否必要):\n").append(confirmSb.toString().trim());
            tpDetail.append("\n\n说明: 精确位置=能知道你的具体地点; 大致位置=只能知道大概区域(如城市); 后台位置=应用退到后台后仍能获取位置.");
            tpDetail.append("\n只列出已获定位权限的应用. 其余启用中的应用没有定位权限, 不逐个列出.");
        }
        if (suspCount == 0 && confirmCount == 0) {
            tpDetail.append("\n没有第三方应用占用敏感位置或已获定位权限.");
        }
        tpDetail.append("\n\n应用来源不作为判断依据; 以下只看当前占用和权限.");
        int tpLevel = suspCount > 0 ? BAD : (confirmCount > 0 ? WARN : OK);
        findings.add(f(tpLevel, "第三方应用检查", tpDetail.toString()));

        // 5b. 危险权限审计 (只读, 仅用户区应用)
        StringBuilder permSb = new StringBuilder();
        int permApps = 0;
        for (ApplicationInfo ai : installed) {
            if ((ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0) continue;
            if (!ai.enabled) continue;
            String sp = sensitivePerms(ctx, ai.packageName);
            if (sp.length() == 0) continue;
            permApps++;
            permSb.append("- ").append(String.valueOf(pm.getApplicationLabel(ai)))
                    .append(" (").append(ai.packageName).append("): ").append(sp).append("\n");
        }
        String permDetail;
        if (permApps == 0) {
            permDetail = "未发现用户区启用应用已获麦克风, 相机, 短信, 通讯录, 后台位置权限.";
        } else {
            permDetail = "已检查用户区启用应用 " + thirdEnabled + " 个, 其中 " + permApps
                    + " 个已获以下敏感权限(需你逐个确认是否必要):\n\n"
                    + permSb.toString().trim()
                    + "\n\n说明: 只列用户区应用(不含系统分区预装). 短信=读短信/收短信/发短信/收彩信; 通讯录=读/写联系人; 后台位置=退到后台仍能定位. 可在系统设置或 adb 撤销权限.";
        }
        findings.add(f(permApps > 0 ? WARN : OK, "危险权限审计", permDetail));

        // 6. 规则中的关注应用
        if (profile == null) {
            findings.add(f(INFO, "关注应用", "未匹配厂商规则, 无关注应用清单."));
        } else if (watch.isEmpty()) {
            findings.add(f(INFO, "关注应用", "匹配规则未配置关注应用."));
        } else {
            int enabledCount = 0;
            for (WatchItem item : watch) {
                String pkg = item.pkg;
                String label = item.label;
                String state;
                int level;
                ApplicationInfo ai;
                try {
                    ai = pm.getApplicationInfo(pkg, 0);
                } catch (PackageManager.NameNotFoundException e) {
                    ai = null;
                }
                if (ai == null) {
                    state = "未安装";
                    level = OK;
                } else if (!ai.enabled) {
                    state = "已禁用";
                    level = OK;
                } else {
                    state = "仍启用";
                    level = WARN;
                    enabledCount++;
                }
                StringBuilder line = new StringBuilder();
                line.append("- ").append(label).append(" (").append(pkg).append("): ").append(state);
                if (item.locationPerms && ai != null) {
                    String perm = locationPerms(ctx, pkg);
                    line.append("\n  已获位置权限: ").append("未授予".equals(perm) ? "无" : perm);
                    if (!"未授予".equals(perm)) {
                        if (ai.enabled) {
                            level = BAD;
                        } else {
                            line.append(" (应用已禁用但权限未撤销)");
                            if (level == OK) level = WARN;
                        }
                    }
                }
                if (item.category != null && item.category.length() > 0) {
                    for (String[] r : replacements) {
                        if (r[0].equals(item.category)) {
                            line.append("\n  替换参考(").append(r[0]).append("): ").append(r[1])
                                    .append(" (").append(r[2]).append("), 获取: ").append(r[3]).append(" ").append(r[4]);
                        }
                    }
                }
                findings.add(f(level, "应用: " + label, line.toString().trim()));
            }
            findings.add(f(enabledCount == 0 ? OK : WARN, "处置应用汇总",
                    enabledCount == 0 ? "关注列表中的应用均已禁用或未安装." : ("仍有 " + enabledCount + " 个关注应用处于启用状态.")));
        }

        // 7. 监控软件名单 (Echap stalkerware-indicators)
        JSONObject swRules = rules != null ? rules.optJSONObject("stalkerware") : null;
        JSONObject swPkgs = swRules != null ? swRules.optJSONObject("packages") : null;
        JSONObject swCerts = swRules != null ? swRules.optJSONObject("certificates") : null;
        if (swRules == null) {
            findings.add(f(INFO, "监控软件名单(Echap)", "规则未包含监控软件名单, 跳过."));
        } else {
            StringBuilder activeSb = new StringBuilder();
            StringBuilder disabledSb = new StringBuilder();
            int activeN = 0;
            int disabledN = 0;
            int installedN = installed.size();
            for (ApplicationInfo ai : installed) {
                String pkg = ai.packageName;
                String label = String.valueOf(pm.getApplicationLabel(ai));
                StringBuilder why = new StringBuilder();
                String vendor = "";
                String type = "";
                JSONObject po = swPkgs != null ? swPkgs.optJSONObject(pkg) : null;
                if (po != null) {
                    vendor = po.optString("vendor", "");
                    type = po.optString("type", "");
                    appendItem(why, "包名在名单中");
                }
                if (swCerts != null && swCerts.length() > 0) {
                    for (String h : certSha1s(pm, ai)) {
                        JSONObject co = swCerts.optJSONObject(h);
                        if (co != null) {
                            if (vendor.length() == 0) {
                                vendor = co.optString("vendor", "");
                                type = co.optString("type", "");
                            }
                            appendItem(why, "签名证书在名单中");
                            break;
                        }
                    }
                }
                if (why.length() == 0) continue;
                String state = ai.enabled ? "仍启用" : "已禁用";
                String line = "- " + label + " (" + pkg + "): " + state
                        + "; 命中: " + why.toString()
                        + (vendor.length() > 0 ? "; 名单: " + vendor : "")
                        + (type.length() > 0 ? " (" + swTypeLabel(type) + ")" : "")
                        + "\n  如需同类功能, 选择你明确同意的正规应用, 参考「替换参考与获取渠道」.";
                if (ai.enabled) {
                    activeN++;
                    activeSb.append(line).append("\n");
                } else {
                    disabledN++;
                    disabledSb.append(line).append("\n");
                }
            }
            StringBuilder detail = new StringBuilder();
            detail.append("已检查已安装应用 ").append(installedN).append(" 个; 名单包名 ")
                    .append(swPkgs != null ? swPkgs.length() : 0).append(" 条, 证书指纹 ")
                    .append(swCerts != null ? swCerts.length() : 0).append(" 条.");
            if (activeN > 0) {
                detail.append("\n\n命中且仍启用(建议卸载):\n").append(activeSb.toString().trim());
            }
            if (disabledN > 0) {
                detail.append("\n\n命中但已禁用(仍建议卸载):\n").append(disabledSb.toString().trim());
            }
            if (activeN == 0 && disabledN == 0) {
                detail.append("\n未发现命中名单的应用.");
            }
            detail.append("\n\n说明: 命中表示包名或签名证书与 Echap 社区名单一致. 名单不完整, 未命中不代表安全. 监控软件可能隐藏包名或使用新签名.");
            int level = activeN > 0 ? BAD : (disabledN > 0 ? WARN : OK);
            findings.add(f(level, "监控软件名单(Echap)", detail.toString()));
        }

        // 7b. 追踪器特征 (Exodus Privacy)
        JSONObject trkRules = rules != null ? rules.optJSONObject("trackers") : null;
        JSONObject trkSigs = trkRules != null ? trkRules.optJSONObject("signatures") : null;
        if (trkSigs == null || trkSigs.length() == 0) {
            findings.add(f(INFO, "追踪器特征(Exodus)", "规则未包含追踪器特征, 跳过."));
        } else {
            final List<String> trkNames = new ArrayList<String>();
            final List<String> trkCats = new ArrayList<String>();
            List<AcNode> nodes = new ArrayList<AcNode>();
            nodes.add(new AcNode());
            Iterator<String> kit = trkSigs.keys();
            while (kit.hasNext()) {
                String tname = kit.next();
                JSONObject to = trkSigs.optJSONObject(tname);
                if (to == null) continue;
                String code = to.optString("code", "");
                if (code.length() == 0) continue;
                StringBuilder cats = new StringBuilder();
                JSONArray ca = to.optJSONArray("categories");
                if (ca != null) {
                    for (int i = 0; i < ca.length(); i++) {
                        String c = ca.optString(i, "");
                        if (c.length() > 0) {
                            if (cats.length() > 0) cats.append(", ");
                            cats.append(c);
                        }
                    }
                }
                int tidx = trkNames.size();
                trkNames.add(tname);
                trkCats.add(cats.toString());
                String[] alts = code.split("\\|");
                for (String alt : alts) {
                    alt = alt.trim();
                    if (alt.startsWith(".")) alt = alt.substring(1);
                    if (alt.length() < 4) continue;
                    addTrackerNeedle(nodes, alt, tidx);
                    if (alt.indexOf('.') >= 0) addTrackerNeedle(nodes, alt.replace('.', '/'), tidx);
                }
            }
            buildTrackerFail(nodes);
            final TrackerAutomaton automaton = buildTrackerAutomaton(nodes);
            int trkApps = 0;
            final List<ApplicationInfo> trkList = new ArrayList<ApplicationInfo>();
            for (ApplicationInfo ai : installed) {
                if ((ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0) continue;
                if (!ai.enabled) continue;
                if (ai.packageName.equals(getPackageName())) continue;
                trkList.add(ai);
            }
            final int trkEnabled = trkList.size();
            final String[] trkLines = new String[trkEnabled];
            final java.util.concurrent.atomic.AtomicInteger trkNext = new java.util.concurrent.atomic.AtomicInteger(0);
            int nThreads = Math.min(4, Math.max(1, trkEnabled));
            Thread[] workers = new Thread[nThreads];
            for (int w = 0; w < nThreads; w++) {
                workers[w] = new Thread(new Runnable() {
                    @Override
                    public void run() {
                        int idx;
                        while ((idx = trkNext.getAndIncrement()) < trkEnabled) {
                            ApplicationInfo ai = trkList.get(idx);
                            Set<Integer> found = new TreeSet<Integer>();
                            scanApkTrackers(ai, automaton, found);
                            if (found.isEmpty()) continue;
                            StringBuilder names = new StringBuilder();
                            for (Integer ti : found) {
                                if (names.length() > 0) names.append(", ");
                                names.append(trkNames.get(ti));
                                if (trkCats.get(ti).length() > 0) names.append(" (").append(trkCats.get(ti)).append(")");
                            }
                            trkLines[idx] = "- " + String.valueOf(pm.getApplicationLabel(ai))
                                    + " (" + ai.packageName + "): " + names;
                        }
                    }
                });
                workers[w].start();
            }
            for (int w = 0; w < nThreads; w++) {
                try {
                    workers[w].join();
                } catch (InterruptedException ignore) {
                }
            }
            StringBuilder trkSb = new StringBuilder();
            for (int i = 0; i < trkEnabled; i++) {
                if (trkLines[i] == null) continue;
                trkApps++;
                trkSb.append(trkLines[i]).append("\n");
            }
            String trkDetail;
            if (trkApps == 0) {
                trkDetail = "已扫描用户区启用应用 " + trkEnabled + " 个, 未发现规则中的追踪器特征.";
            } else {
                trkDetail = "已扫描用户区启用应用 " + trkEnabled + " 个, 其中 " + trkApps
                        + " 个命中追踪器特征(内含统计/广告/崩溃上报 SDK):\n\n" + trkSb.toString().trim()
                        + "\n\n说明: 命中表示应用内嵌对应 SDK, 不等于恶意. 特征来自 Exodus Privacy, 共 "
                        + trkNames.size() + " 个. 如不需要该应用, 可卸载或换用同类开源应用.";
            }
            findings.add(f(trkApps > 0 ? WARN : OK, "追踪器特征(Exodus)", trkDetail));
        }

        // 7c. 签名核对 (规则 common.signerPins)
        JSONObject commonForPin = rules != null ? rules.optJSONObject("common") : null;
        JSONArray pins = commonForPin != null ? commonForPin.optJSONArray("signerPins") : null;
        if (pins == null || pins.length() == 0) {
            findings.add(f(INFO, "签名核对", "规则未配置签名指纹, 跳过."));
        } else {
            StringBuilder pinSb = new StringBuilder();
            int pinBad = 0;
            int pinOk = 0;
            for (int i = 0; i < pins.length(); i++) {
                JSONObject po = pins.optJSONObject(i);
                if (po == null) continue;
                String pkg = po.optString("pkg", "");
                String name = po.optString("name", pkg);
                String expect = po.optString("sha256", "").toUpperCase();
                if (pkg.length() == 0 || expect.length() == 0) continue;
                ApplicationInfo ai;
                try {
                    ai = pm.getApplicationInfo(pkg, 0);
                } catch (PackageManager.NameNotFoundException e) {
                    ai = null;
                }
                if (ai == null) {
                    pinSb.append("- ").append(name).append(" (").append(pkg).append("): 未安装\n");
                    continue;
                }
                List<String> got = certSha256s(pm, ai);
                if (got.contains(expect)) {
                    pinOk++;
                    pinSb.append("- ").append(name).append(" (").append(pkg).append("): 签名符合\n");
                } else {
                    pinBad++;
                    pinSb.append("- ").append(name).append(" (").append(pkg).append("): 签名不符! 当前 ")
                            .append(got.isEmpty() ? "无法读取" : got).append(", 期望 ").append(expect).append("\n");
                }
            }
            int pinLevel = pinBad > 0 ? BAD : (pinOk > 0 ? OK : INFO);
            findings.add(f(pinLevel, "签名核对", pinSb.toString().trim()
                    + "\n\n说明: 核对已安装应用签名证书的 SHA-256 是否与规则一致. 不符可能表示应用被替换或并非官方版本."));
        }

        // 7. 设备管理员
        DevicePolicyManager dpm = (DevicePolicyManager) ctx.getSystemService(Context.DEVICE_POLICY_SERVICE);
        java.util.List<ComponentName> admins = dpm != null ? dpm.getActiveAdmins() : null;
        if (admins == null || admins.isEmpty()) {
            findings.add(f(OK, "设备管理员", "没有应用拥有设备管理员权限."));
        } else {
            StringBuilder sb = new StringBuilder();
            for (ComponentName cn : admins) sb.append("- ").append(cn.flattenToString()).append("\n");
            findings.add(f(WARN, "设备管理员", "存在设备管理员:\n" + sb.toString().trim()));
        }

        // 8. 系统定位开关
        int loc;
        try {
            loc = Settings.Secure.getInt(ctx.getContentResolver(), "location_mode");
        } catch (Exception e) {
            loc = -1;
        }
        if (loc == 0) {
            findings.add(f(OK, "系统定位", "已关闭."));
        } else if (loc == -1) {
            findings.add(f(WARN, "系统定位", "无法读取定位开关状态."));
        } else {
            findings.add(f(WARN, "系统定位", "当前已开启(模式 " + loc + "). 若不需要定位可关闭."));
        }

        if (!replacements.isEmpty() || !guide.isEmpty()) {
            StringBuilder rp = new StringBuilder();
            rp.append("仅在你确实需要同类功能时参考. 优先从官方渠道获取, 核对包名; 不在第三方 APK 站下载.\n");
            if (!replacements.isEmpty()) {
                rp.append("\n常见类别推荐(开源):\n");
                for (String[] r : replacements) {
                    rp.append("- ").append(r[0]).append(": ").append(r[1]).append(" (").append(r[2]).append("), ")
                            .append(r[3]).append(" ").append(r[4]).append("\n");
                }
            }
            if (!guide.isEmpty()) {
                rp.append("\n获取渠道:\n");
                for (String[] g : guide) {
                    rp.append("- ").append(g[0]).append(": ").append(g[1]);
                    if (g[2].length() > 0) rp.append(" - ").append(g[2]);
                    rp.append("\n");
                }
            }
            findings.add(f(INFO, "替换参考与获取渠道", rp.toString().trim()));
        }

        return findings;
    }

    private java.util.Set<String> parsePkgSet(String value) {
        java.util.Set<String> set = new java.util.HashSet<String>();
        if (TextUtils.isEmpty(value) || "null".equals(value)) return set;
        for (String s : value.split(":")) {
            if (s.isEmpty()) continue;
            ComponentName cn = ComponentName.unflattenFromString(s);
            set.add(cn != null ? cn.getPackageName() : s);
        }
        return set;
    }

    private void appendItem(StringBuilder sb, String item) {
        if (sb.length() > 0) sb.append(", ");
        sb.append(item);
    }

    private void collectHomeWl(JSONObject obj, List<String[]> out) {
        if (obj == null) return;
        JSONArray arr = obj.optJSONArray("homeWhitelist");
        if (arr == null) return;
        for (int i = 0; i < arr.length(); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o == null) continue;
            String pkg = o.optString("pkg", "");
            if (pkg.length() == 0) continue;
            boolean dup = false;
            for (String[] e : out) if (e[0].equals(pkg)) dup = true;
            if (dup) continue;
            out.add(new String[]{pkg, o.optString("name", pkg), o.optString("note", "")});
        }
    }

    private void collectImeWl(JSONObject obj, List<String> out) {
        if (obj == null) return;
        JSONArray arr = obj.optJSONArray("imeWhitelist");
        if (arr == null) return;
        for (int i = 0; i < arr.length(); i++) {
            String pkg = arr.optString(i, "");
            if (pkg.length() > 0 && !out.contains(pkg)) out.add(pkg);
        }
    }

    private String locationPerms(Context ctx, String pkg) {
        String[] perms = {
                android.Manifest.permission.ACCESS_FINE_LOCATION,
                android.Manifest.permission.ACCESS_COARSE_LOCATION,
                "android.permission.ACCESS_BACKGROUND_LOCATION"
        };
        String[] names = {"精确位置", "大致位置", "后台位置"};
        StringBuilder granted = new StringBuilder();
        for (int i = 0; i < perms.length; i++) {
            if (PackageManager.PERMISSION_GRANTED == ctx.getPackageManager().checkPermission(perms[i], pkg)) {
                if (granted.length() > 0) granted.append("、");
                granted.append(names[i]);
            }
        }
        return granted.length() == 0 ? "未授予" : granted.toString();
    }

    private boolean hasAnyPerm(PackageManager pm, String pkg, String[] perms) {
        for (String p : perms) {
            if (PackageManager.PERMISSION_GRANTED == pm.checkPermission(p, pkg)) return true;
        }
        return false;
    }

    private String sensitivePerms(Context ctx, String pkg) {
        PackageManager pm = ctx.getPackageManager();
        StringBuilder sb = new StringBuilder();
        if (hasAnyPerm(pm, pkg, new String[]{android.Manifest.permission.RECORD_AUDIO})) appendItem(sb, "麦克风");
        if (hasAnyPerm(pm, pkg, new String[]{android.Manifest.permission.CAMERA})) appendItem(sb, "相机");
        if (hasAnyPerm(pm, pkg, new String[]{
                android.Manifest.permission.READ_SMS,
                android.Manifest.permission.RECEIVE_SMS,
                android.Manifest.permission.SEND_SMS,
                android.Manifest.permission.RECEIVE_MMS})) appendItem(sb, "短信");
        if (hasAnyPerm(pm, pkg, new String[]{
                android.Manifest.permission.READ_CONTACTS,
                android.Manifest.permission.WRITE_CONTACTS})) appendItem(sb, "通讯录");
        if (hasAnyPerm(pm, pkg, new String[]{android.Manifest.permission.ACCESS_BACKGROUND_LOCATION})) appendItem(sb, "后台位置");
        return sb.toString();
    }

    private boolean isAppEnabled(PackageManager pm, String pkg) {
        try {
            ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
            return ai.enabled;
        } catch (PackageManager.NameNotFoundException e) {
            return false;
        }
    }

    private String getSecure(Context ctx, String key) {
        try {
            return Settings.Secure.getString(ctx.getContentResolver(), key);
        } catch (Exception e) {
            return null;
        }
    }

    private Finding f(int level, String title, String detail) {
        Finding x = new Finding();
        x.level = level;
        x.title = title;
        x.detail = detail;
        return x;
    }

    private void show(List<Finding> findings) {
        listContainer.removeAllViews();
        int bad = 0, warn = 0, ok = 0, info = 0;
        for (Finding x : findings) {
            if (x.level == BAD) bad++;
            else if (x.level == WARN) warn++;
            else if (x.level == INFO) info++;
            else ok++;
        }
        String infoSuffix = info > 0 ? ", " + info + " 项说明" : "";
        if (bad > 0) {
            summaryView.setText("发现 " + bad + " 项风险, " + warn + " 项注意, " + ok + " 项正常" + infoSuffix);
            summaryView.setTextColor(Color.rgb(185, 28, 28));
            summaryView.setBackground(makeRoundedBg(Color.rgb(254, 242, 242), dp(12), Color.rgb(252, 165, 165)));
        } else if (warn > 0) {
            summaryView.setText("没有高风险项; " + warn + " 项注意, " + ok + " 项正常" + infoSuffix);
            summaryView.setTextColor(Color.rgb(180, 83, 9));
            summaryView.setBackground(makeRoundedBg(Color.rgb(255, 251, 235), dp(12), Color.rgb(252, 211, 77)));
        } else {
            summaryView.setText("全部 " + ok + " 项正常" + infoSuffix);
            summaryView.setTextColor(Color.rgb(21, 128, 61));
            summaryView.setBackground(makeRoundedBg(Color.rgb(240, 253, 244), dp(12), Color.rgb(134, 239, 172)));
        }

        for (Finding x : findings) {
            LinearLayout card = new LinearLayout(this);
            card.setOrientation(LinearLayout.VERTICAL);
            card.setBackground(makeCardBg(x.level));
            card.setPadding(dp(14), dp(12), dp(14), dp(14));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = dp(10);
            card.setLayoutParams(lp);
            if (Build.VERSION.SDK_INT >= 21) card.setElevation(dp(1));

            LinearLayout head = new LinearLayout(this);
            head.setOrientation(LinearLayout.HORIZONTAL);
            head.setGravity(Gravity.CENTER_VERTICAL);

            View dot = new View(this);
            GradientDrawable dotBg = new GradientDrawable();
            dotBg.setShape(GradientDrawable.OVAL);
            dotBg.setColor(statusColor(x.level));
            dot.setBackground(dotBg);
            LinearLayout.LayoutParams dotLp = new LinearLayout.LayoutParams(dp(9), dp(9));
            dot.setLayoutParams(dotLp);
            head.addView(dot);

            TextView t = new TextView(this);
            t.setText(x.title);
            t.setTextSize(15.5f);
            t.setTypeface(Typeface.DEFAULT_BOLD);
            t.setTextColor(Color.rgb(15, 23, 42));
            LinearLayout.LayoutParams tLp = new LinearLayout.LayoutParams(
                    0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            tLp.leftMargin = dp(8);
            t.setLayoutParams(tLp);
            head.addView(t);

            TextView chip = new TextView(this);
            String label = x.level == BAD ? "风险" : (x.level == WARN ? "注意" : (x.level == INFO ? "说明" : "正常"));
            chip.setText(label);
            chip.setTextSize(11);
            chip.setTypeface(Typeface.DEFAULT_BOLD);
            chip.setTextColor(statusColor(x.level));
            GradientDrawable chipBg = new GradientDrawable();
            chipBg.setCornerRadius(dp(9));
            chipBg.setColor(chipTint(x.level));
            chip.setBackground(chipBg);
            chip.setPadding(dp(8), dp(2), dp(8), dp(3));
            head.addView(chip);
            card.addView(head);

            TextView d = new TextView(this);
            d.setText(x.detail);
            d.setTextSize(13);
            d.setTextColor(Color.rgb(71, 85, 105));
            d.setLineSpacing(dp(3), 1f);
            LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            dlp.topMargin = dp(8);
            d.setLayoutParams(dlp);
            card.addView(d);

            listContainer.addView(card);
        }
    }

    private int statusColor(int level) {
        if (level == BAD) return Color.rgb(220, 38, 38);
        if (level == WARN) return Color.rgb(217, 119, 6);
        if (level == INFO) return Color.rgb(37, 99, 235);
        return Color.rgb(22, 163, 74);
    }

    private int chipTint(int level) {
        if (level == BAD) return Color.rgb(254, 226, 226);
        if (level == WARN) return Color.rgb(254, 243, 199);
        if (level == INFO) return Color.rgb(219, 234, 254);
        return Color.rgb(220, 252, 231);
    }

    private GradientDrawable makeRoundedBg(int fill, int radiusPx, int strokeColor) {
        GradientDrawable g = new GradientDrawable();
        g.setCornerRadius(radiusPx);
        g.setColor(fill);
        if (strokeColor != 0) g.setStroke(dp(1), strokeColor);
        return g;
    }

    private GradientDrawable makeCardBg(int level) {
        return makeRoundedBg(Color.WHITE, dp(14), Color.rgb(226, 232, 240));
    }

    private String swTypeLabel(String type) {
        if ("watchware".equalsIgnoreCase(type)) return "监控软件(公开监控类)";
        if ("stalkerware".equalsIgnoreCase(type)) return "间谍软件(隐蔽监控类)";
        return type == null ? "" : type;
    }

    private void collectReplacements(JSONObject obj, List<String[]> repl, List<String[]> guide) {
        if (obj == null) return;
        JSONArray arr = obj.optJSONArray("replacements");
        if (arr != null) {
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o == null) continue;
                String category = o.optString("category", "");
                String name = o.optString("name", "");
                String pkg = o.optString("pkg", "");
                String source = o.optString("source", "");
                String url = o.optString("url", "");
                if (category.length() == 0 || name.length() == 0) continue;
                boolean dup = false;
                for (String[] e : repl) {
                    if (e[0].equals(category) && e[1].equals(name) && e[2].equals(pkg)) dup = true;
                }
                if (dup) continue;
                repl.add(new String[]{category, name, pkg, source, url});
            }
        }
        JSONArray garr = obj.optJSONArray("replacementGuide");
        if (garr != null) {
            for (int i = 0; i < garr.length(); i++) {
                JSONObject o = garr.optJSONObject(i);
                if (o == null) continue;
                String name = o.optString("name", "");
                String url = o.optString("url", "");
                String note = o.optString("note", "");
                if (name.length() == 0) continue;
                boolean dup = false;
                for (String[] e : guide) if (e[0].equals(name)) dup = true;
                if (dup) continue;
                guide.add(new String[]{name, url, note});
            }
        }
    }

    private List<String> certSha1s(PackageManager pm, ApplicationInfo ai) {
        List<String> out = new ArrayList<String>();
        try {
            PackageInfo pi = pm.getPackageInfo(ai.packageName,
                    PackageManager.GET_SIGNING_CERTIFICATES | PackageManager.GET_SIGNATURES);
            Signature[] sigs = null;
            if (Build.VERSION.SDK_INT >= 28 && pi.signingInfo != null) {
                sigs = pi.signingInfo.getApkContentsSigners();
                if (sigs == null) sigs = pi.signingInfo.getSigningCertificateHistory();
            }
            if (sigs == null) sigs = pi.signatures;
            if (sigs != null) {
                for (Signature s : sigs) {
                    try {
                        MessageDigest md = MessageDigest.getInstance("SHA-1");
                        byte[] d = md.digest(s.toByteArray());
                        StringBuilder sb = new StringBuilder();
                        for (byte b : d) sb.append(String.format("%02X", b));
                        out.add(sb.toString());
                    } catch (Exception ignore) {
                    }
                }
            }
        } catch (Exception ignore) {
        }
        return out;
    }

    private static class AcNode {
        int[] next = new int[128];
        int fail = 0;
        List<Integer> out;
    }

    private void addTrackerNeedle(List<AcNode> nodes, String lit, int tidx) {
        byte[] b;
        try {
            b = lit.getBytes("UTF-8");
        } catch (Exception e) {
            return;
        }
        int cur = 0;
        for (byte x : b) {
            int c = x & 0xff;
            if (c >= 128) return;
            int nxt = nodes.get(cur).next[c];
            if (nxt == 0) {
                nxt = nodes.size();
                nodes.get(cur).next[c] = nxt;
                nodes.add(new AcNode());
            }
            cur = nxt;
        }
        AcNode end = nodes.get(cur);
        if (end.out == null) end.out = new ArrayList<Integer>();
        if (!end.out.contains(Integer.valueOf(tidx))) end.out.add(Integer.valueOf(tidx));
    }

    private void buildTrackerFail(List<AcNode> nodes) {
        java.util.ArrayDeque<Integer> q = new java.util.ArrayDeque<Integer>();
        AcNode root = nodes.get(0);
        for (int c = 0; c < 128; c++) {
            int v = root.next[c];
            if (v != 0) {
                nodes.get(v).fail = 0;
                q.add(Integer.valueOf(v));
            }
        }
        while (!q.isEmpty()) {
            int u = q.poll().intValue();
            AcNode nu = nodes.get(u);
            AcNode fu = nodes.get(nu.fail);
            if (fu.out != null) {
                if (nu.out == null) nu.out = new ArrayList<Integer>();
                nu.out.addAll(fu.out);
            }
            for (int c = 0; c < 128; c++) {
                int v = nu.next[c];
                if (v != 0) {
                    nodes.get(v).fail = fu.next[c];
                    q.add(Integer.valueOf(v));
                }
            }
        }
    }

    private static class TrackerAutomaton {
        int[] trans;
        int[][] outs;
    }

    private TrackerAutomaton buildTrackerAutomaton(List<AcNode> nodes) {
        int n = nodes.size();
        TrackerAutomaton a = new TrackerAutomaton();
        a.trans = new int[n * 128];
        a.outs = new int[n][];
        int[] fail = new int[n];
        for (int i = 0; i < n; i++) {
            AcNode nd = nodes.get(i);
            fail[i] = nd.fail;
            if (nd.out != null && !nd.out.isEmpty()) {
                int[] arr = new int[nd.out.size()];
                for (int k = 0; k < arr.length; k++) arr[k] = nd.out.get(k).intValue();
                a.outs[i] = arr;
            }
        }
        AcNode root = nodes.get(0);
        java.util.ArrayDeque<Integer> q = new java.util.ArrayDeque<Integer>();
        for (int c = 0; c < 128; c++) {
            int v = root.next[c];
            if (v != 0) {
                a.trans[c] = v;
                q.add(Integer.valueOf(v));
            }
        }
        while (!q.isEmpty()) {
            int u = q.poll().intValue();
            AcNode nu = nodes.get(u);
            int base = u * 128;
            int fbase = fail[u] * 128;
            for (int c = 0; c < 128; c++) {
                int v = nu.next[c];
                if (v != 0) {
                    a.trans[base + c] = v;
                    q.add(Integer.valueOf(v));
                } else {
                    a.trans[base + c] = a.trans[fbase + c];
                }
            }
        }
        return a;
    }

    private void scanStreamForTrackers(InputStream in, TrackerAutomaton a, Set<Integer> found) throws Exception {
        int[] trans = a.trans;
        int[][] outs = a.outs;
        int state = 0;
        byte[] buf = new byte[65536];
        int n;
        while ((n = in.read(buf)) > 0) {
            for (int i = 0; i < n; i++) {
                int c = buf[i] & 0xff;
                if (c >= 128) {
                    state = 0;
                    continue;
                }
                state = trans[state * 128 + c];
                int[] o = outs[state];
                if (o != null) {
                    for (int k = 0; k < o.length; k++) found.add(o[k]);
                }
            }
        }
    }

    private void scanApkTrackers(ApplicationInfo ai, TrackerAutomaton automaton, Set<Integer> found) {
        List<String> paths = new ArrayList<String>();
        if (ai.sourceDir != null) paths.add(ai.sourceDir);
        if (ai.splitSourceDirs != null) {
            for (String s : ai.splitSourceDirs) if (s != null) paths.add(s);
        }
        for (String path : paths) {
            ZipFile zf = null;
            try {
                zf = new ZipFile(path);
                Enumeration<? extends ZipEntry> en = zf.entries();
                while (en.hasMoreElements()) {
                    ZipEntry ze = en.nextElement();
                    String name = ze.getName();
                    if (!(name.startsWith("classes") && name.endsWith(".dex"))) continue;
                    InputStream in = zf.getInputStream(ze);
                    try {
                        scanStreamForTrackers(in, automaton, found);
                    } finally {
                        in.close();
                    }
                }
            } catch (Throwable ignore) {
            } finally {
                if (zf != null) { try { zf.close(); } catch (Exception ignore) {} }
            }
        }
    }

    private List<String> certSha256s(PackageManager pm, ApplicationInfo ai) {
        List<String> out = new ArrayList<String>();
        try {
            PackageInfo pi = pm.getPackageInfo(ai.packageName,
                    PackageManager.GET_SIGNING_CERTIFICATES | PackageManager.GET_SIGNATURES);
            Signature[] sigs = null;
            if (Build.VERSION.SDK_INT >= 28 && pi.signingInfo != null) {
                sigs = pi.signingInfo.getApkContentsSigners();
                if (sigs == null) sigs = pi.signingInfo.getSigningCertificateHistory();
            }
            if (sigs == null) sigs = pi.signatures;
            if (sigs != null) {
                for (Signature s : sigs) {
                    try {
                        MessageDigest md = MessageDigest.getInstance("SHA-256");
                        byte[] d = md.digest(s.toByteArray());
                        StringBuilder sb = new StringBuilder();
                        for (byte b : d) sb.append(String.format("%02X", b));
                        out.add(sb.toString());
                    } catch (Exception ignore) {
                    }
                }
            }
        } catch (Exception ignore) {
        }
        return out;
    }

    private int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }
}
