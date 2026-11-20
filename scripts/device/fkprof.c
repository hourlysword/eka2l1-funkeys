/* SPDX-License-Identifier: GPL-2.0-or-later
 *
 * From my other FunKey S projects (measure_mhz()'s add chain in a function of
 * its own, so that the SDK's compiler can build it, and the -s option, came
 * along the way). Here: the default target is
 * the emulator ("eka2l1_funkey"), and -d ends the profile after a number of
 * seconds, so that one run can profile two scenes (scripts/device/devrun.sh
 * starts one fkprof for each). scripts/device/fkreport.py turns the output
 * into a report. It costs the target 1-2% of its speed.
 */
/*
 * fkprof - system-wide sampling profiler for the FunKey S
 *
 * Waits for a process (default "eka2l1_funkey") to start, then samples the CPU
 * 1000 times per second with a perf software clock until that process exits.
 * Writes what ran where to a text file: per process, per thread of the
 * target, kernel functions, user space addresses of the target, plus memory,
 * swap and CPU clock information. The file is rewritten every 15 seconds, so
 * it is also usable if the target is killed.
 *
 * usage: fkprof [-p name] [-o file] [-w seconds to wait for the target]
 *               [-s seconds to skip once the target has started]
 *               [-d seconds to profile (default: until the target exits)]
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <linux/perf_event.h>

#define PERIOD_NS   1000000
#define RING_PAGES  64
#define IP_BITS     16
#define TASK_BITS   10
#define FLAG_KERNEL 1
#define FLAG_TARGET 2

typedef struct {
    uint64_t ip;
    uint32_t count;
    uint32_t flags;
} ip_entry;

typedef struct {
    int id;
    int used;
    uint32_t count;
    uint32_t kcount;
    char comm[20];
} task_entry;

typedef struct {
    uint64_t addr;
    uint32_t name;
} ksym;

typedef struct {
    int pid;
    unsigned long long ticks;
    char comm[20];
} cpu_entry;

static volatile sig_atomic_t stop = 0;
static const char *target_name = "eka2l1_funkey";
static const char *out_path = "fkprof.txt";
static int target = 0;

static ip_entry ips[1 << IP_BITS];
static uint32_t ip_used = 0;
static uint32_t ip_dropped = 0;
static task_entry procs[1 << TASK_BITS];
static task_entry threads[1 << TASK_BITS];
static uint64_t samples = 0;
static uint64_t lost = 0;
static uint64_t target_samples = 0;

static ksym *ksyms = NULL;
static char *ksym_names = NULL;
static int ksym_count = 0;

static char *start_vmstat = NULL, *last_vmstat = NULL;
static char *start_meminfo = NULL, *last_meminfo = NULL;
static char *start_stat = NULL, *last_stat = NULL;
static char *last_maps = NULL, *last_status = NULL, *last_swaps = NULL;
static cpu_entry *start_cpu = NULL, *last_cpu = NULL;
static int start_cpu_count = 0, last_cpu_count = 0;
static cpu_entry *start_tcpu = NULL, *last_tcpu = NULL;
static int start_tcpu_count = 0, last_tcpu_count = 0;
static unsigned long max_swap_kb = 0;
static double measured_mhz = 0;
static char clock_info[256] = "";
static char perf_error[128] = "";
static struct timespec t_start;

static void on_signal(int sig)
{
    (void)sig;
    stop = 1;
}

static double now_s(void)
{
    struct timespec t;

    clock_gettime(CLOCK_MONOTONIC, &t);
    return (t.tv_sec - t_start.tv_sec) + (t.tv_nsec - t_start.tv_nsec) / 1e9;
}

static char *read_file(const char *path)
{
    size_t size = 0, cap = 8192;
    char *buf = NULL;
    int fd = open(path, O_RDONLY);

    if (fd < 0) {
        return NULL;
    }
    buf = malloc(cap + 1);
    while (buf) {
        ssize_t r = read(fd, buf + size, cap - size);

        if (r <= 0) {
            break;
        }
        size += r;
        if (size == cap) {
            char *p = realloc(buf, cap * 2 + 1);

            if (!p) {
                break;
            }
            buf = p;
            cap *= 2;
        }
    }
    close(fd);
    if (buf) {
        buf[size] = 0;
    }
    return buf;
}

static void replace(char **dst, char *src)
{
    if (src) {
        free(*dst);
        *dst = src;
    }
}

static void read_comm(int pid, int tid, char *comm, size_t size)
{
    char path[64] = {0};
    char *s = NULL;

    if (pid == 0) {
        snprintf(comm, size, "[idle]");
        return;
    }
    if (tid) {
        snprintf(path, sizeof(path), "/proc/%d/task/%d/comm", pid, tid);
    }
    else {
        snprintf(path, sizeof(path), "/proc/%d/comm", pid);
    }
    s = read_file(path);
    snprintf(comm, size, "%s", s ? s : "?");
    comm[strcspn(comm, "\n")] = 0;
    free(s);
}

static int find_target(void)
{
    DIR *d = opendir("/proc");
    struct dirent *e = NULL;
    int found = 0;

    while (d && (e = readdir(d)) && !found) {
        char comm[20] = {0};

        if (!isdigit((unsigned char)e->d_name[0])) {
            continue;
        }
        read_comm(atoi(e->d_name), 0, comm, sizeof(comm));
        if (!strcmp(comm, target_name)) {
            found = atoi(e->d_name);
        }
    }
    if (d) {
        closedir(d);
    }
    return found;
}

static uint32_t hash32(uint64_t v, int bits)
{
    uint32_t x = (uint32_t)v ^ (uint32_t)(v >> 32);

    return (x * 2654435761u) >> (32 - bits);
}

static void count_ip(uint64_t ip, uint32_t flags)
{
    uint32_t mask = (1u << IP_BITS) - 1;
    uint32_t i = hash32(ip ^ ((uint64_t)flags << 60), IP_BITS);

    for (;;) {
        if (ips[i].count && (ips[i].ip == ip) && (ips[i].flags == flags)) {
            ips[i].count++;
            return;
        }
        if (ips[i].count == 0) {
            if (ip_used >= (mask * 7) / 8) {
                ip_dropped++;
                return;
            }
            ips[i].ip = ip;
            ips[i].flags = flags;
            ips[i].count = 1;
            ip_used++;
            return;
        }
        i = (i + 1) & mask;
    }
}

static task_entry *task_for(task_entry *table, int id, int pid, int tid)
{
    uint32_t mask = (1u << TASK_BITS) - 1;
    uint32_t i = hash32((uint64_t)id, TASK_BITS);
    uint32_t n = 0;

    for (n = 0; n <= mask; n++) {
        if (table[i].used && (table[i].id == id)) {
            return &table[i];
        }
        if (!table[i].used) {
            table[i].used = 1;
            table[i].id = id;
            read_comm(pid, tid, table[i].comm, sizeof(table[i].comm));
            return &table[i];
        }
        i = (i + 1) & mask;
    }
    return NULL;
}

static void handle_sample(uint64_t ip, uint32_t pid, uint32_t tid, int kernel)
{
    task_entry *t = task_for(procs, (int)pid, (int)pid, 0);

    samples++;
    if (t) {
        t->count++;
        t->kcount += kernel;
    }
    if (pid == 0) {
        return;
    }
    if ((int)pid == target) {
        target_samples++;
        t = task_for(threads, (int)tid, (int)pid, (int)tid);
        if (t) {
            t->count++;
            t->kcount += kernel;
        }
        // 16 byte buckets for user space addresses, plenty for symbols
        count_ip(kernel ? ip : (ip & ~(uint64_t)15), FLAG_TARGET | (kernel ? FLAG_KERNEL : 0));
    }
    else if (kernel) {
        count_ip(ip, FLAG_KERNEL);
    }
}

static void drain(struct perf_event_mmap_page *mp, size_t page)
{
    uint8_t *data = (uint8_t *)mp + page;
    uint64_t size = (uint64_t)RING_PAGES * page;
    uint64_t head = mp->data_head;
    uint64_t tail = mp->data_tail;
    uint8_t rec[256];

    __sync_synchronize();
    while (tail < head) {
        struct perf_event_header h;
        uint64_t off = tail % size;
        uint32_t len = 0;

        if (off + sizeof(h) <= size) {
            memcpy(&h, data + off, sizeof(h));
        }
        else {
            uint64_t first = size - off;

            memcpy(&h, data + off, first);
            memcpy((uint8_t *)&h + first, data, sizeof(h) - first);
        }
        if (h.size < sizeof(h)) {
            break;
        }
        len = h.size < sizeof(rec) ? h.size : sizeof(rec);
        if (off + len <= size) {
            memcpy(rec, data + off, len);
        }
        else {
            uint64_t first = size - off;

            memcpy(rec, data + off, first);
            memcpy(rec + first, data, len - first);
        }
        if ((h.type == PERF_RECORD_SAMPLE) && (len >= sizeof(h) + 16)) {
            uint64_t ip = 0;
            uint32_t pid = 0, tid = 0;
            int kernel = (h.misc & PERF_RECORD_MISC_CPUMODE_MASK) == PERF_RECORD_MISC_KERNEL;

            memcpy(&ip, rec + sizeof(h), 8);
            memcpy(&pid, rec + sizeof(h) + 8, 4);
            memcpy(&tid, rec + sizeof(h) + 12, 4);
            handle_sample(ip, pid, tid, kernel);
        }
        else if ((h.type == PERF_RECORD_LOST) && (len >= sizeof(h) + 16)) {
            uint64_t n = 0;

            memcpy(&n, rec + sizeof(h) + 8, 8);
            lost += n;
        }
        tail += h.size;
    }
    __sync_synchronize();
    mp->data_tail = tail;
}

static int cmp_ksym(const void *a, const void *b)
{
    const ksym *x = a, *y = b;

    return (x->addr > y->addr) - (x->addr < y->addr);
}

static void load_ksyms(void)
{
    char *s = read_file("/proc/kallsyms");
    char *line = s, *next = NULL;
    size_t cap = 0, names = 0;
    int n = 0;

    if (!s) {
        return;
    }
    for (line = s; *line; line++) {
        cap += (*line == '\n');
    }
    ksyms = malloc((cap + 1) * sizeof(ksym));
    ksym_names = malloc(strlen(s) + 1);
    if (!ksyms || !ksym_names) {
        free(s);
        return;
    }
    for (line = s; line && *line; line = next) {
        unsigned long long addr = 0;
        char type = 0, name[128] = {0};

        next = strchr(line, '\n');
        if (next) {
            *next++ = 0;
        }
        if (sscanf(line, "%llx %c %127s", &addr, &type, name) != 3) {
            continue;
        }
        if ((addr == 0) || !strchr("tTwW", type)) {
            continue;
        }
        ksyms[n].addr = addr;
        ksyms[n].name = names;
        strcpy(ksym_names + names, name);
        names += strlen(name) + 1;
        n++;
    }
    qsort(ksyms, n, sizeof(ksym), cmp_ksym);
    ksym_count = n;
    free(s);
}

static int ksym_index(uint64_t ip)
{
    int lo = 0, hi = ksym_count - 1, best = -1;

    while (lo <= hi) {
        int mid = (lo + hi) / 2;

        if (ksyms[mid].addr <= ip) {
            best = mid;
            lo = mid + 1;
        }
        else {
            hi = mid - 1;
        }
    }
    return best;
}

static int cpu_snapshot(int pid, cpu_entry **out)
{
    char path[64] = {0};
    DIR *d = NULL;
    struct dirent *e = NULL;
    int n = 0, cap = 64;
    cpu_entry *list = malloc(cap * sizeof(cpu_entry));

    if (pid) {
        snprintf(path, sizeof(path), "/proc/%d/task", pid);
    }
    else {
        snprintf(path, sizeof(path), "/proc");
    }
    d = opendir(path);
    while (list && d && (e = readdir(d))) {
        char file[384] = {0};
        char *s = NULL, *p = NULL;
        unsigned long long ut = 0, st = 0;

        if (!isdigit((unsigned char)e->d_name[0])) {
            continue;
        }
        snprintf(file, sizeof(file), "%s/%s/stat", path, e->d_name);
        s = read_file(file);
        p = s ? strrchr(s, ')') : NULL;
        if (p && (sscanf(p + 2, "%*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %llu %llu", &ut, &st) == 2)) {
            if (n == cap) {
                cpu_entry *l = realloc(list, cap * 2 * sizeof(cpu_entry));

                if (!l) {
                    free(s);
                    break;
                }
                list = l;
                cap *= 2;
            }
            list[n].pid = atoi(e->d_name);
            list[n].ticks = ut + st;
            *p = 0;
            snprintf(list[n].comm, sizeof(list[n].comm), "%s", strchr(s, '(') ? strchr(s, '(') + 1 : "?");
            n++;
        }
        free(s);
    }
    if (d) {
        closedir(d);
    }
    *out = list;
    return n;
}

static void snapshot(int first)
{
    char path[64] = {0};
    char *status = NULL;

    if (first) {
        start_vmstat = read_file("/proc/vmstat");
        start_meminfo = read_file("/proc/meminfo");
        start_stat = read_file("/proc/stat");
        start_cpu_count = cpu_snapshot(0, &start_cpu);
        start_tcpu_count = cpu_snapshot(target, &start_tcpu);
    }
    replace(&last_vmstat, read_file("/proc/vmstat"));
    replace(&last_meminfo, read_file("/proc/meminfo"));
    replace(&last_stat, read_file("/proc/stat"));
    replace(&last_swaps, read_file("/proc/swaps"));
    snprintf(path, sizeof(path), "/proc/%d/maps", target);
    replace(&last_maps, read_file(path));
    snprintf(path, sizeof(path), "/proc/%d/status", target);
    status = read_file(path);
    if (status) {
        char *p = strstr(status, "VmSwap:");

        if (p && ((unsigned long)atol(p + 7) > max_swap_kb)) {
            max_swap_kb = atol(p + 7);
        }
        replace(&last_status, status);
    }
    if (kill(target, 0) == 0) {
        cpu_entry *list = NULL;
        int n = cpu_snapshot(0, &list);

        if (list) {
            free(last_cpu);
            last_cpu = list;
            last_cpu_count = n;
        }
        n = cpu_snapshot(target, &list);
        if (list && n) {
            free(last_tcpu);
            last_tcpu = list;
            last_tcpu_count = n;
        }
        else {
            free(list);
        }
    }
}

static unsigned long long vm_value(const char *text, const char *key)
{
    size_t len = strlen(key);
    const char *p = text;

    while (p && *p) {
        if (!strncmp(p, key, len) && ((p[len] == ' ') || (p[len] == ':') || (p[len] == '\t'))) {
            return strtoull(p + len + 1, NULL, 10);
        }
        p = strchr(p, '\n');
        p = p ? p + 1 : NULL;
    }
    return 0;
}

static int cmp_task(const void *a, const void *b)
{
    const task_entry *x = a, *y = b;

    return (y->count > x->count) - (y->count < x->count);
}

static int cmp_ip(const void *a, const void *b)
{
    const ip_entry *x = a, *y = b;

    return (y->count > x->count) - (y->count < x->count);
}

static int cmp_cpu(const void *a, const void *b)
{
    const cpu_entry *x = a, *y = b;

    return (y->ticks > x->ticks) - (y->ticks < x->ticks);
}

static void print_tasks(FILE *f, task_entry *table, const char *title)
{
    static task_entry sorted[1 << TASK_BITS];
    int i = 0, n = 0;

    for (i = 0; i < (1 << TASK_BITS); i++) {
        if (table[i].used && table[i].count) {
            sorted[n++] = table[i];
        }
    }
    qsort(sorted, n, sizeof(task_entry), cmp_task);
    fprintf(f, "\n[%s] samples kernel_samples id name\n", title);
    for (i = 0; i < n; i++) {
        fprintf(f, "%u %u %d %s\n", sorted[i].count, sorted[i].kcount, sorted[i].id, sorted[i].comm);
    }
}

static void print_cpu_delta(FILE *f, cpu_entry *a, int na, cpu_entry *b, int nb, const char *title)
{
    cpu_entry *d = NULL;
    int i = 0, j = 0, n = 0;

    if (!b || !nb) {
        return;
    }
    d = malloc(nb * sizeof(cpu_entry));
    for (i = 0; d && (i < nb); i++) {
        unsigned long long before = 0;

        for (j = 0; j < na; j++) {
            if (a[j].pid == b[i].pid) {
                before = a[j].ticks;
                break;
            }
        }
        d[n] = b[i];
        d[n].ticks = b[i].ticks - before;
        if (d[n].ticks) {
            n++;
        }
    }
    if (d) {
        qsort(d, n, sizeof(cpu_entry), cmp_cpu);
    }
    fprintf(f, "\n[%s] clock_ticks id name\n", title);
    for (i = 0; i < n; i++) {
        fprintf(f, "%llu %d %s\n", d[i].ticks, d[i].pid, d[i].comm);
    }
    free(d);
}

static void dump(int final)
{
    static ip_entry sorted[1 << IP_BITS];
    char tmp[512] = {0};
    FILE *f = NULL;
    uint32_t *kcounts = NULL;
    int i = 0, n = 0;
    const char *vm_keys[] = {
        "pgmajfault", "pgfault", "pswpin", "pswpout", "pgpgin", "pgpgout",
        "pgsteal_kswapd", "pgsteal_direct", "pgscan_kswapd", "pgscan_direct",
        "workingset_refault", "allocstall", NULL
    };

    snprintf(tmp, sizeof(tmp), "%s.tmp", out_path);
    f = fopen(tmp, "w");
    if (!f) {
        return;
    }
    fprintf(f, "fkprof 1 target=%s pid=%d final=%d\n", target_name, target, final);
    fprintf(f, "elapsed_s %.1f\n", now_s());
    fprintf(f, "period_ns %d\n", PERIOD_NS);
    fprintf(f, "samples %llu target %llu lost %llu ip_entries %u ip_dropped %u\n",
        (unsigned long long)samples, (unsigned long long)target_samples,
        (unsigned long long)lost, ip_used, ip_dropped);
    if (perf_error[0]) {
        fprintf(f, "perf_error %s\n", perf_error);
    }
    fprintf(f, "measured_mhz %.0f\n", measured_mhz);
    fprintf(f, "%s\n", clock_info);
    fprintf(f, "max_vmswap_kb %lu\n", max_swap_kb);

    fprintf(f, "\n[vmstat delta]\n");
    for (i = 0; vm_keys[i] && start_vmstat && last_vmstat; i++) {
        fprintf(f, "%s %llu\n", vm_keys[i], vm_value(last_vmstat, vm_keys[i]) - vm_value(start_vmstat, vm_keys[i]));
    }
    fprintf(f, "\n[stat start]\n%.*s\n", start_stat ? (int)strcspn(start_stat, "\n") : 0, start_stat ? start_stat : "");
    fprintf(f, "[stat end]\n%.*s\n", last_stat ? (int)strcspn(last_stat, "\n") : 0, last_stat ? last_stat : "");
    fprintf(f, "\n[meminfo start]\n%s", start_meminfo ? start_meminfo : "");
    fprintf(f, "\n[meminfo end]\n%s", last_meminfo ? last_meminfo : "");
    fprintf(f, "\n[swaps]\n%s", last_swaps ? last_swaps : "");
    fprintf(f, "\n[status]\n%s", last_status ? last_status : "");

    print_tasks(f, procs, "processes");
    print_tasks(f, threads, "target threads");
    print_cpu_delta(f, start_cpu, start_cpu_count, last_cpu, last_cpu_count, "proc cpu delta");
    print_cpu_delta(f, start_tcpu, start_tcpu_count, last_tcpu, last_tcpu_count, "proc target thread cpu delta");

    // kernel functions, separately for the target and everything else
    kcounts = calloc(ksym_count ? ksym_count * 2 : 1, sizeof(uint32_t));
    fprintf(f, "\n[kernel] samples in_target symbol\n");
    for (i = 0; kcounts && (i < (1 << IP_BITS)); i++) {
        if (ips[i].count && (ips[i].flags & FLAG_KERNEL)) {
            int k = ksym_index(ips[i].ip);

            if (k >= 0) {
                kcounts[k * 2 + ((ips[i].flags & FLAG_TARGET) ? 1 : 0)] += ips[i].count;
            }
            else {
                fprintf(f, "%u %d 0x%llx\n", ips[i].count, (ips[i].flags & FLAG_TARGET) ? 1 : 0,
                    (unsigned long long)ips[i].ip);
            }
        }
    }
    n = 0;
    for (i = 0; kcounts && (i < ksym_count * 2); i++) {
        if (kcounts[i]) {
            sorted[n].ip = (uint64_t)i;
            sorted[n].count = kcounts[i];
            n++;
        }
    }
    qsort(sorted, n, sizeof(ip_entry), cmp_ip);
    for (i = 0; i < n; i++) {
        fprintf(f, "%u %d %s\n", sorted[i].count, (int)(sorted[i].ip & 1),
            ksym_names + ksyms[sorted[i].ip / 2].name);
    }
    free(kcounts);

    n = 0;
    for (i = 0; i < (1 << IP_BITS); i++) {
        if (ips[i].count && (ips[i].flags == FLAG_TARGET)) {
            sorted[n++] = ips[i];
        }
    }
    qsort(sorted, n, sizeof(ip_entry), cmp_ip);
    fprintf(f, "\n[user] samples address (16 byte buckets, target only)\n");
    for (i = 0; i < n; i++) {
        fprintf(f, "%u %llx\n", sorted[i].count, (unsigned long long)sorted[i].ip);
    }
    fprintf(f, "\n[maps]\n%s", last_maps ? last_maps : "");
    fprintf(f, "\n[end]\n");
    fclose(f);
    rename(tmp, out_path);
}

// A chain of dependent adds runs at one add per cycle on Cortex-A7 (and x86).
// On its own: GCC counts the .rept block as one instruction, so next to the
// floating-point code below its constants ended up out of vldr's reach
static __attribute__((noinline)) uint32_t add_chain(uint32_t loops)
{
    uint32_t v = 0;

    while (loops--) {
#if defined(__arm__)
        __asm__ volatile(
            ".rept 100\n"
            "add %0, %0, #1\n"
            ".endr\n" : "+r"(v));
#elif defined(__x86_64__) || defined(__i386__)
        __asm__ volatile(
            ".rept 100\n"
            "add $1, %0\n"
            ".endr\n" : "+r"(v));
#else
        v += loops;
#endif
    }
    return v;
}

static double measure_mhz(void)
{
    double best = 0;
    int run = 0;

    for (run = 0; run < 5; run++) {
        struct timespec a, b;
        double t = 0;

        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &a);
        add_chain(200000);
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &b);
        t = (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9;
        if ((t > 0) && ((200000.0 * 100 / t / 1e6) > best)) {
            best = 200000.0 * 100 / t / 1e6;
        }
    }
    return best;
}

// cpufreq view plus the PLL the V3s CPU really runs from (CCU at 0x01c20000)
static void read_clock(void)
{
    const char *cf = "/sys/devices/system/cpu/cpu0/cpufreq";
    char path[128] = {0};
    char *gov = NULL, *cur = NULL, *max = NULL, *hw = NULL;
    int len = 0;

    snprintf(path, sizeof(path), "%s/scaling_governor", cf);
    gov = read_file(path);
    snprintf(path, sizeof(path), "%s/scaling_cur_freq", cf);
    cur = read_file(path);
    snprintf(path, sizeof(path), "%s/scaling_max_freq", cf);
    max = read_file(path);
    snprintf(path, sizeof(path), "%s/cpuinfo_cur_freq", cf);
    hw = read_file(path);
    len = snprintf(clock_info, sizeof(clock_info), "cpufreq governor=%.*s cur=%.*s max=%.*s hw=%.*s",
        gov ? (int)strcspn(gov, "\n") : 1, gov ? gov : "?",
        cur ? (int)strcspn(cur, "\n") : 1, cur ? cur : "?",
        max ? (int)strcspn(max, "\n") : 1, max ? max : "?",
        hw ? (int)strcspn(hw, "\n") : 1, hw ? hw : "?");
    free(gov);
    free(cur);
    free(max);
    free(hw);
    (void)len;

#if defined(__arm__)
    {
        int fd = open("/dev/mem", O_RDONLY | O_SYNC);
        volatile uint32_t *ccu = NULL;

        if (fd >= 0) {
            ccu = mmap(NULL, 4096, PROT_READ, MAP_SHARED, fd, 0x01c20000);
            if (ccu != MAP_FAILED) {
                uint32_t pll = ccu[0];
                uint32_t axi = ccu[0x50 / 4];
                uint32_t n = ((pll >> 8) & 0x1f) + 1, k = ((pll >> 4) & 3) + 1;
                uint32_t m = (pll & 3) + 1, p = 1u << ((pll >> 16) & 3);

                snprintf(clock_info + len, sizeof(clock_info) - len,
                    "\npll_cpux 0x%08x (%u MHz) cpu_axi_cfg 0x%08x", pll, 24 * n * k / (m * p), axi);
                munmap((void *)ccu, 4096);
            }
            close(fd);
        }
    }
#endif
}

static int open_perf(size_t page, struct perf_event_mmap_page **mp)
{
    struct perf_event_attr a;
    void *ring = NULL;
    int fd = -1;

    memset(&a, 0, sizeof(a));
    a.size = sizeof(a);
    a.type = PERF_TYPE_SOFTWARE;
    a.config = PERF_COUNT_SW_CPU_CLOCK;
    a.sample_period = PERIOD_NS;
    a.sample_type = PERF_SAMPLE_IP | PERF_SAMPLE_TID;
    a.disabled = 1;
    a.exclude_hv = 1;
    fd = syscall(__NR_perf_event_open, &a, -1, 0, -1, 0);
    if (fd < 0) {
        snprintf(perf_error, sizeof(perf_error), "perf_event_open: %s", strerror(errno));
        return -1;
    }
    ring = mmap(NULL, (RING_PAGES + 1) * page, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (ring == MAP_FAILED) {
        snprintf(perf_error, sizeof(perf_error), "mmap: %s", strerror(errno));
        close(fd);
        return -1;
    }
    *mp = ring;
    ioctl(fd, PERF_EVENT_IOC_ENABLE, 0);
    return fd;
}

int main(int argc, char **argv)
{
    struct perf_event_mmap_page *mp = NULL;
    size_t page = sysconf(_SC_PAGESIZE);
    double wait_s = 120, skip_s = 0, duration_s = 0, last_check = 0, last_snap = 0, last_dump = 0;
    int opt = 0, fd = -1;

    while ((opt = getopt(argc, argv, "p:o:w:s:d:")) != -1) {
        switch (opt) {
        case 'p':
            target_name = optarg;
            break;
        case 'o':
            out_path = optarg;
            break;
        case 'w':
            wait_s = atof(optarg);
            break;
        case 's':
            skip_s = atof(optarg);
            break;
        case 'd':
            duration_s = atof(optarg);
            break;
        default:
            fprintf(stderr, "usage: %s [-p process name] [-o output file] [-w seconds to wait] [-s seconds to skip] "
                    "[-d seconds to profile]\n", argv[0]);
            return 1;
        }
    }
    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);
    signal(SIGHUP, on_signal);
    clock_gettime(CLOCK_MONOTONIC, &t_start);

    measured_mhz = measure_mhz();
    read_clock();
    load_ksyms();
    while (!stop && !(target = find_target())) {
        if (now_s() > wait_s) {
            fprintf(stderr, "fkprof: %s did not start\n", target_name);
            return 1;
        }
        usleep(200000);
    }
    if (stop) {
        return 0;
    }
    /* -s: the target's start-up (loading, compiling its code) left out */
    if (skip_s > 0) {
        double found = now_s();

        while (!stop && now_s() - found < skip_s) {
            if ((kill(target, 0) != 0) && (errno == ESRCH)) {
                return 0;
            }
            usleep(100000);
        }
        if (stop) {
            return 0;
        }
    }
    snapshot(1);
    fd = open_perf(page, &mp);
    clock_gettime(CLOCK_MONOTONIC, &t_start);
    while (!stop) {
        double t = 0;

        usleep(100000);
        if (fd >= 0) {
            drain(mp, page);
        }
        t = now_s();
        if ((duration_s > 0) && (t >= duration_s)) {
            break;
        }
        if (t - last_check >= 1) {
            last_check = t;
            if ((kill(target, 0) != 0) && (errno == ESRCH)) {
                break;
            }
        }
        if (t - last_snap >= 5) {
            last_snap = t;
            snapshot(0);
        }
        if (t - last_dump >= 15) {
            last_dump = t;
            dump(0);
        }
    }
    if (fd >= 0) {
        ioctl(fd, PERF_EVENT_IOC_DISABLE, 0);
        drain(mp, page);
    }
    dump(1);
    return 0;
}
