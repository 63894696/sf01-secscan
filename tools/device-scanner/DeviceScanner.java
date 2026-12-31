package org.sf01.scan;

import java.io.BufferedReader;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * 设备端追踪器扫描器 (在 Android 上用 app_process 运行, 避免 PC 拉取 APK).
 *
 * 用法:
 *   CLASSPATH=/data/local/tmp/sf01-scanner.dex app_process /system/bin org.sf01.scan.DeviceScanner sigs.tsv < apps.tsv
 * 输入:
 *   sigs.tsv: 每行 name<TAB>label<TAB>code (code 为 Exodus 特征, 用 | 分隔, . 匹配 . 或 /)
 *   stdin:    每行 pkg<TAB>apk_path
 * 输出:
 *   每行 pkg<TAB>label1, label2
 */
public class DeviceScanner {

    private static class AcNode {
        int[] next = new int[128];
        int fail = 0;
        List<Integer> out;
    }

    private static class Automaton {
        int[] trans;
        int[][] outs;
    }

    private static void addNeedle(List<AcNode> nodes, String lit, int idx) {
        int cur = 0;
        for (int k = 0; k < lit.length(); k++) {
            char ch = lit.charAt(k);
            if (ch >= 128) return;
            int c = ch;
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
        if (!end.out.contains(Integer.valueOf(idx))) end.out.add(Integer.valueOf(idx));
    }

    private static Automaton build(List<AcNode> nodes) {
        int n = nodes.size();
        int[] fail = new int[n];
        java.util.ArrayDeque<Integer> q = new java.util.ArrayDeque<Integer>();
        AcNode root = nodes.get(0);
        for (int c = 0; c < 128; c++) {
            int v = root.next[c];
            if (v != 0) {
                fail[v] = 0;
                q.add(Integer.valueOf(v));
            }
        }
        while (!q.isEmpty()) {
            int u = q.poll().intValue();
            AcNode nu = nodes.get(u);
            AcNode fu = nodes.get(fail[u]);
            if (fu.out != null) {
                if (nu.out == null) nu.out = new ArrayList<Integer>();
                nu.out.addAll(fu.out);
            }
            for (int c = 0; c < 128; c++) {
                int v = nu.next[c];
                if (v != 0) {
                    fail[v] = fu.next[c];
                    q.add(Integer.valueOf(v));
                }
            }
        }
        Automaton a = new Automaton();
        a.trans = new int[n * 128];
        a.outs = new int[n][];
        for (int i = 0; i < n; i++) {
            AcNode nd = nodes.get(i);
            if (nd.out != null && !nd.out.isEmpty()) {
                int[] arr = new int[nd.out.size()];
                for (int k = 0; k < arr.length; k++) arr[k] = nd.out.get(k).intValue();
                a.outs[i] = arr;
            }
        }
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

    private static void scanStream(InputStream in, Automaton a, boolean[] found) throws Exception {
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
                    for (int k = 0; k < o.length; k++) found[o[k]] = true;
                }
            }
        }
    }

    private static void scanApk(String path, Automaton a, boolean[] found) {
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
                    scanStream(in, a, found);
                } finally {
                    in.close();
                }
            }
        } catch (Throwable ignore) {
        } finally {
            if (zf != null) {
                try {
                    zf.close();
                } catch (Exception ignore) {
                }
            }
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 1) {
            System.err.println("usage: DeviceScanner sigs.tsv < apps.tsv");
            System.exit(2);
        }
        final List<String> labels = new ArrayList<String>();
        List<AcNode> nodes = new ArrayList<AcNode>();
        nodes.add(new AcNode());
        BufferedReader sr = new BufferedReader(new InputStreamReader(new FileInputStream(args[0]), "UTF-8"));
        try {
            String line;
            while ((line = sr.readLine()) != null) {
                if (line.length() == 0) continue;
                String[] p = line.split("\t", 3);
                if (p.length < 3) continue;
                int idx = labels.size();
                labels.add(p[1]);
                String code = p[2];
                for (String alt : code.split("\\|")) {
                    alt = alt.trim();
                    if (alt.startsWith(".")) alt = alt.substring(1);
                    if (alt.length() < 4) continue;
                    addNeedle(nodes, alt, idx);
                    if (alt.indexOf('.') >= 0) addNeedle(nodes, alt.replace('.', '/'), idx);
                }
            }
        } finally {
            sr.close();
        }
        final Automaton automaton = build(nodes);
        final int labelCount = labels.size();

        final List<String> pkgs = new ArrayList<String>();
        final List<String> paths = new ArrayList<String>();
        BufferedReader ar = new BufferedReader(new InputStreamReader(System.in, "UTF-8"));
        try {
            String line;
            while ((line = ar.readLine()) != null) {
                if (line.length() == 0) continue;
                String[] p = line.split("\t", 2);
                if (p.length < 2) continue;
                pkgs.add(p[0]);
                paths.add(p[1]);
            }
        } finally {
            ar.close();
        }
        final int count = pkgs.size();
        final String[] results = new String[count];
        final AtomicInteger next = new AtomicInteger(0);
        int nThreads = Math.min(4, Math.max(1, count));
        Thread[] workers = new Thread[nThreads];
        for (int w = 0; w < nThreads; w++) {
            workers[w] = new Thread(new Runnable() {
                @Override
                public void run() {
                    int i;
                    while ((i = next.getAndIncrement()) < count) {
                        boolean[] found = new boolean[labelCount];
                        scanApk(paths.get(i), automaton, found);
                        Set<Integer> idxs = new TreeSet<Integer>();
                        for (int k = 0; k < found.length; k++) if (found[k]) idxs.add(Integer.valueOf(k));
                        if (idxs.isEmpty()) continue;
                        StringBuilder sb = new StringBuilder();
                        for (Integer k : idxs) {
                            if (sb.length() > 0) sb.append(", ");
                            sb.append(labels.get(k.intValue()));
                        }
                        results[i] = pkgs.get(i) + "\t" + sb;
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
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < count; i++) {
            if (results[i] != null) out.append(results[i]).append("\n");
        }
        System.out.print(out.toString());
        System.out.flush();
    }
}
