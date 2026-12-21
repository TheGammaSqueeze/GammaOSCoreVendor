// SPDX-License-Identifier: GPL-2.0
/*
 * rgdds_bfi: backlight black frame insertion probe for the Anbernic RG DDS.
 *
 * Both panel backlights are single-channel PWMs of the pmxr2230 LPG (light pulse generator):
 * top = pwms@ea00 (qcom,dsi-display-pri), bottom = pwms@eb00 (qcom,dsi-display-sec). The display
 * driver runs each one as a 10 kHz PWM whose duty sets the brightness. This module leaves that
 * carrier and duty alone and gates each channel per frame: userspace (bfid) waits for the
 * panel's vblank and writes "1" (lit) or "0" (dark) to /sys/kernel/rgdds_bfi/top or /bottom.
 *
 * Gate modes (module parameter or node "mode", same for both panels):
 *   0  output gate: dark = ENABLE_CONTROL output bit off; lit = value MSB, LSB, PWM_SYNC, output
 *      bit on (the sequence that worked on the Duo Lite pm6125, where the output bit alone left
 *      the panel black).
 *   1  value gate: the output stays on; dark = value 0 + PWM_SYNC, lit = the saved value +
 *      PWM_SYNC. Keeps the carrier running at all times.
 *
 * Lit level: with the light on for only part of each frame, the driver's own value would look
 * much darker than without BFI (and black at the lowest settings). The lit pulse therefore uses
 * driver value * frame period / lit time (both measured from the gate writes), clamped to 511 and
 * never below min_lit, so a panel the driver has on is always visibly lit. Only a panel the
 * driver has off (disabled or duty 0) stays dark.
 *
 * On disable and on unload the value and enable registers are recomputed from the driver's
 * current pwm state (duty/period, enabled), so the panel ends exactly where the driver wants it.
 * Only PWM registers are touched.
 */
#include <linux/device.h>
#include <linux/kobject.h>
#include <linux/ktime.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/platform_device.h>
#include <linux/pwm.h>
#include <linux/regmap.h>
#include <linux/sysfs.h>

static char *top_dev = "c42d000.qcom,spmi:qcom,pmxr2230@1:pwms@ea00";
module_param(top_dev, charp, 0444);
static char *bot_dev = "c42d000.qcom,spmi:qcom,pmxr2230@1:pwms@eb00";
module_param(bot_dev, charp, 0444);
static uint mode;
module_param(mode, uint, 0444);
/* lowest lit value (9-bit) for a panel the driver has on; settable live in min_lit */
static uint min_lit = 24;
module_param(min_lit, uint, 0444);
/* 1 = scale the lit value by frame period / lit time; settable live in comp */
static uint comp = 1;
module_param(comp, uint, 0444);
/* BFI level as bfid runs it (0 off, 1..3 = 25/50/75% dark), reported in status only */
static uint level = 2;
module_param(level, uint, 0444);

#define DEF_PERIOD_NS 16667000ULL
#define DEF_LIT_NS    8000000ULL

#define R_SUBTYPE     0x05
#define R_SIZE_CLK    0x41
#define R_VALUE_LSB   0x44
#define R_VALUE_MSB   0x45
#define R_ENABLE      0x46
#define R_SYNC        0x47
#define NSAVE         7     /* 0x41..0x47 */
#define SUBTYPE_PWM   0x0b
#define SUBTYPE_LPG   0x11
#define EN_OUT        0x80

struct panel {
	const char *name;
	struct device *dev;
	struct regmap *map;
	unsigned int base;
	u8 saved[NSAVE];        /* the driver's current config: lit = these values */
	struct pwm_device *pwm; /* the display driver's pwm, read only: its applied state */
	struct pwm_state seen;  /* last applied state taken into saved[] */
	bool have_seen_init;
	bool parked;            /* the driver has the backlight off: hands off */
	bool have_written;
	u8 w_lsb, w_en;         /* what the gate last left in VALUE_LSB / ENABLE */
	u64 t_lit;              /* time of the last lit gate (0 = none yet) */
	u64 period_ns, lit_ns;  /* measured frame period and lit window */
	unsigned int drv_val;   /* the driver's value (9-bit) */
	unsigned int lit_val;   /* the value the lit pulse writes */
	unsigned long gates, errors, applies, foreign, parked_gates;
	u64 ns_sum, ns_max;
};

static struct panel g_p[2] = { { .name = "top" }, { .name = "bottom" } };
static struct kobject *g_kobj;
static DEFINE_MUTEX(g_lock);
static bool g_on;

static int rd(struct panel *p, unsigned int off, unsigned int *v)
{
	return regmap_read(p->map, p->base + off, v);
}

static int wr(struct panel *p, unsigned int off, unsigned int v)
{
	return regmap_write(p->map, p->base + off, v);
}

static u8 sv(struct panel *p, unsigned int reg)
{
	return p->saved[reg - R_SIZE_CLK];
}

static int follow_driver(struct panel *p);

/* duty/period in 9-bit counts, as the LPG driver programs SIZE_CLK 0x07 */
static unsigned int duty_counts(const struct pwm_state *st)
{
	unsigned int v = st->period ? (unsigned int)div64_u64(st->duty_cycle * 512, st->period) : 0;

	return v > 511 ? 511 : v;
}

/*
 * Puts the channel where the display driver wants it now, computed from its current pwm state
 * (not from a saved copy, which can be stale): value = duty in 9-bit counts, output bit = enabled.
 * The other enable bits come from the register as it is.
 */
static int restore(struct panel *p)
{
	struct pwm_state st = p->pwm->state;
	unsigned int en, size, v;
	int rc;

	rc = rd(p, R_SIZE_CLK, &size);
	rc = rc ?: rd(p, R_ENABLE, &en);
	if (rc)
		return rc;
	if (size != 0x07) {
		/* not the 9-bit setup this module knows: leave the driver's registers alone */
		pr_warn("rgdds_bfi: %s size_clk 0x%x, not restored\n", p->name, size);
		return 0;
	}
	v = (st.enabled && st.duty_cycle) ? duty_counts(&st) : 0;
	rc = wr(p, R_VALUE_MSB, v >> 8);
	rc = rc ?: wr(p, R_VALUE_LSB, v & 0xff);
	rc = rc ?: wr(p, R_SYNC, 0x01);
	rc = rc ?: wr(p, R_ENABLE, st.enabled ? (en | EN_OUT) : (en & ~EN_OUT));
	p->have_seen_init = false;
	return rc;
}

/* lit value: driver value scaled by frame period / lit time, clamped, with the min_lit floor */
static void update_lit(struct panel *p)
{
	u64 v = p->drv_val;

	if (comp && p->lit_ns)
		v = div64_u64(v * p->period_ns + p->lit_ns / 2, p->lit_ns);
	if (v < min_lit)
		v = min_lit;
	if (v > 511)
		v = 511;
	p->lit_val = v;
}

/*
 * Follows the display driver: whenever its pwm state (enabled, duty, period) changes, the
 * driver has just programmed the channel, so its registers become the new lit config. The
 * value is cross-checked against the duty (9-bit) in case a gate write landed between the
 * driver's register writes and its state update. A disabled pwm or zero duty parks the panel:
 * no gate writes until the driver turns it on again.
 */
static int follow_driver(struct panel *p)
{
	struct pwm_state st = p->pwm->state;
	unsigned int v, want;
	int i, rc;

	if (p->have_seen_init && st.enabled == p->seen.enabled && st.duty_cycle == p->seen.duty_cycle
	    && st.period == p->seen.period)
		return 0;
	if (p->have_seen_init)
		p->applies++;
	p->have_seen_init = true;
	p->seen = st;
	p->parked = !st.enabled || !st.duty_cycle;
	for (i = 0; i < NSAVE; i++) {
		rc = rd(p, R_SIZE_CLK + i, &v);
		if (rc)
			return rc;
		p->saved[i] = v;
	}
	if (p->saved[0] == 0x07) {
		want = duty_counts(&st);
		v = (sv(p, R_VALUE_MSB) << 8) | sv(p, R_VALUE_LSB);
		if (want > 511)
			want = 511;
		if (v + 1 < want || v > want + 1) {
			p->saved[R_VALUE_LSB - R_SIZE_CLK] = want & 0xff;
			p->saved[R_VALUE_MSB - R_SIZE_CLK] = want >> 8;
		}
	}
	if (st.enabled)
		p->saved[R_ENABLE - R_SIZE_CLK] |= EN_OUT;
	else
		p->saved[R_ENABLE - R_SIZE_CLK] &= ~EN_OUT;
	p->drv_val = (sv(p, R_VALUE_MSB) << 8) | sv(p, R_VALUE_LSB);
	p->have_written = false;
	return 0;
}

static int gate(struct panel *p, bool lit)
{
	unsigned int lsb, en;
	int rc;

	rc = follow_driver(p);
	if (rc)
		return rc;
	if (p->parked) {
		p->parked_gates++;
		return 0;
	}
	update_lit(p);
	/* a register changed behind both the gate and the driver's pwm state: a second writer */
	if (p->have_written && !rd(p, R_VALUE_LSB, &lsb) && !rd(p, R_ENABLE, &en)
	    && (lsb != p->w_lsb || en != p->w_en))
		p->foreign++;
	if (mode == 1) {
		rc = wr(p, R_VALUE_MSB, lit ? p->lit_val >> 8 : 0);
		rc = rc ?: wr(p, R_VALUE_LSB, lit ? p->lit_val & 0xff : 0);
		rc = rc ?: wr(p, R_SYNC, 0x01);
		p->w_lsb = lit ? p->lit_val & 0xff : 0;
		p->w_en = sv(p, R_ENABLE);
	} else if (!lit) {
		rc = wr(p, R_ENABLE, sv(p, R_ENABLE) & ~EN_OUT);
		p->w_en = sv(p, R_ENABLE) & ~EN_OUT;
	} else {
		rc = wr(p, R_VALUE_MSB, p->lit_val >> 8);
		rc = rc ?: wr(p, R_VALUE_LSB, p->lit_val & 0xff);
		rc = rc ?: wr(p, R_SYNC, 0x01);
		rc = rc ?: wr(p, R_ENABLE, sv(p, R_ENABLE) | EN_OUT);
		p->w_lsb = p->lit_val & 0xff;
		p->w_en = sv(p, R_ENABLE) | EN_OUT;
	}
	p->have_written = true;
	return rc;
}

/*
 * Frame period = time between two lit gates, lit time = lit gate to the following dark gate.
 * Samples outside a sane range (a missed frame, a stalled writer) are ignored; accepted ones go
 * into a running average (1/8 weight) so one late wake-up barely moves the level.
 */
static void measure(struct panel *p, bool lit, u64 now)
{
	u64 d;

	if (!p->t_lit) {
		if (lit)
			p->t_lit = now;
		return;
	}
	d = now - p->t_lit;
	if (lit) {
		if (d > 5000000ULL && d < 40000000ULL)
			p->period_ns = p->period_ns - (p->period_ns >> 3) + (d >> 3);
		p->t_lit = now;
	} else if (d > 300000ULL && d < 40000000ULL) {
		p->lit_ns = p->lit_ns - (p->lit_ns >> 3) + (d >> 3);
	}
	if (p->lit_ns > p->period_ns)
		p->lit_ns = p->period_ns;
}

static ssize_t gate_store(struct panel *p, const char *buf, size_t n)
{
	ktime_t t0;
	u64 d;
	int rc = 0;

	mutex_lock(&g_lock);
	if (g_on) {
		bool lit = buf[0] != '0';

		t0 = ktime_get();
		measure(p, lit, ktime_to_ns(t0));
		rc = gate(p, lit);
		d = ktime_to_ns(ktime_sub(ktime_get(), t0));
		p->gates++;
		p->ns_sum += d;
		if (d > p->ns_max)
			p->ns_max = d;
		if (rc)
			p->errors++;
	}
	mutex_unlock(&g_lock);
	return rc ? rc : n;
}

static ssize_t top_store(struct kobject *k, struct kobj_attribute *a, const char *buf, size_t n)
{
	return gate_store(&g_p[0], buf, n);
}

static ssize_t bottom_store(struct kobject *k, struct kobj_attribute *a, const char *buf,
			    size_t n)
{
	return gate_store(&g_p[1], buf, n);
}

static ssize_t enable_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	return sysfs_emit(buf, "%d\n", g_on);
}

static ssize_t enable_store(struct kobject *k, struct kobj_attribute *a, const char *buf,
			    size_t n)
{
	bool want;
	int i, rc = 0;

	if (kstrtobool(buf, &want))
		return -EINVAL;
	mutex_lock(&g_lock);
	if (want && !g_on) {
		for (i = 0; i < 2 && !rc; i++) {
			struct panel *p = &g_p[i];

			p->gates = p->errors = p->applies = p->foreign = p->parked_gates = 0;
			p->ns_sum = p->ns_max = 0;
			p->have_seen_init = false;
			p->t_lit = 0;
			p->period_ns = DEF_PERIOD_NS;
			/* seeded from the level; the measured lit window takes over within frames */
			p->lit_ns = level ? DEF_PERIOD_NS * (4 - level) / 4 : DEF_LIT_NS;
			rc = follow_driver(p);
		}
		if (!rc)
			g_on = true;
	} else if (!want && g_on) {
		for (i = 0; i < 2; i++)
			rc = restore(&g_p[i]) ?: rc;
		g_on = false;
	}
	mutex_unlock(&g_lock);
	return rc ? rc : n;
}

static ssize_t mode_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	return sysfs_emit(buf, "%u\n", mode);
}

static ssize_t mode_store(struct kobject *k, struct kobj_attribute *a, const char *buf,
			  size_t n)
{
	unsigned int v;
	int rc = 0;

	if (kstrtouint(buf, 0, &v) || v > 1)
		return -EINVAL;
	mutex_lock(&g_lock);
	if (g_on)
		rc = -EBUSY;   /* change it while disabled, so each mode starts from a restore */
	else
		mode = v;
	mutex_unlock(&g_lock);
	return rc ? rc : n;
}

static ssize_t status_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	unsigned int r[2][NSAVE] = { { 0 } };
	int i, j, len;

	mutex_lock(&g_lock);
	for (i = 0; i < 2; i++)
		for (j = 0; j < NSAVE; j++)
			rd(&g_p[i], R_SIZE_CLK + j, &r[i][j]);
	len = sysfs_emit(buf, "on %d level %u (%u%% dark) mode %u min_lit %u comp %u\n", g_on, level,
			level * 25, mode, min_lit, comp);
	for (i = 0; i < 2; i++) {
		struct panel *p = &g_p[i];

		len += sysfs_emit_at(buf, len,
			"%s 0x%x gates %lu errors %lu applies %lu foreign %lu parked %d/%lu duty %llu/%llu en %d drv_val %u lit_val %u lit_us %llu period_us %llu avg_us %llu max_us %llu regs %02x %02x %02x %02x %02x %02x %02x saved %*phN\n",
			p->name, p->base, p->gates, p->errors, p->applies, p->foreign, p->parked,
			p->parked_gates, p->pwm->state.duty_cycle, p->pwm->state.period, p->pwm->state.enabled,
			p->drv_val, p->parked ? 0 : p->lit_val, div64_u64(p->lit_ns, 1000),
			div64_u64(p->period_ns, 1000),
			p->gates ? div64_u64(p->ns_sum, p->gates) / 1000 : 0, div64_u64(p->ns_max, 1000),
			r[i][0], r[i][1], r[i][2], r[i][3], r[i][4], r[i][5], r[i][6], NSAVE, p->saved);
	}
	mutex_unlock(&g_lock);
	return len;
}

/* both channels' registers 0x00..0xff (one line of 16 per row), for comparing states */
static ssize_t regs_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	unsigned int v;
	int i, r, c, len = 0;

	mutex_lock(&g_lock);
	for (i = 0; i < 2; i++)
		for (r = 0; r < 256; r += 16) {
			len += sysfs_emit_at(buf, len, "%s %04x:", g_p[i].name, g_p[i].base + r);
			for (c = 0; c < 16; c++)
				len += sysfs_emit_at(buf, len, rd(&g_p[i], r + c, &v) ? " --" : " %02x", v);
			len += sysfs_emit_at(buf, len, "\n");
		}
	mutex_unlock(&g_lock);
	return len;
}

static ssize_t uint_attr_store(uint *dst, unsigned int max, const char *buf, size_t n)
{
	unsigned int v;

	if (kstrtouint(buf, 0, &v) || v > max)
		return -EINVAL;
	mutex_lock(&g_lock);
	*dst = v;
	mutex_unlock(&g_lock);
	return n;
}

static ssize_t min_lit_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	return sysfs_emit(buf, "%u\n", min_lit);
}

static ssize_t min_lit_store(struct kobject *k, struct kobj_attribute *a, const char *buf,
			     size_t n)
{
	return uint_attr_store(&min_lit, 511, buf, n);
}

static ssize_t comp_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	return sysfs_emit(buf, "%u\n", comp);
}

static ssize_t comp_store(struct kobject *k, struct kobj_attribute *a, const char *buf, size_t n)
{
	return uint_attr_store(&comp, 1, buf, n);
}

static ssize_t level_show(struct kobject *k, struct kobj_attribute *a, char *buf)
{
	return sysfs_emit(buf, "%u\n", level);
}

static ssize_t level_store(struct kobject *k, struct kobj_attribute *a, const char *buf,
			   size_t n)
{
	return uint_attr_store(&level, 3, buf, n);
}

static struct kobj_attribute a_level = __ATTR(level, 0644, level_show, level_store);
static struct kobj_attribute a_min_lit = __ATTR(min_lit, 0644, min_lit_show, min_lit_store);
static struct kobj_attribute a_comp = __ATTR(comp, 0644, comp_show, comp_store);
static struct kobj_attribute a_regs = __ATTR(regs, 0400, regs_show, NULL);
static struct kobj_attribute a_enable = __ATTR(enable, 0644, enable_show, enable_store);
static struct kobj_attribute a_mode = __ATTR(mode, 0644, mode_show, mode_store);
static struct kobj_attribute a_top = __ATTR(top, 0200, NULL, top_store);
static struct kobj_attribute a_bottom = __ATTR(bottom, 0200, NULL, bottom_store);
static struct kobj_attribute a_status = __ATTR(status, 0444, status_show, NULL);
static struct attribute *attrs[] = { &a_enable.attr, &a_mode.attr, &a_top.attr, &a_bottom.attr,
				     &a_status.attr, &a_regs.attr, &a_min_lit.attr, &a_comp.attr,
				     &a_level.attr,
				     NULL };
static const struct attribute_group group = { .attrs = attrs };

static void put_panels(void)
{
	int i;

	for (i = 0; i < 2; i++)
		if (g_p[i].dev) {
			put_device(g_p[i].dev);
			g_p[i].dev = NULL;
		}
}

/*
 * The LPG driver embeds its struct pwm_chip in its driver data. Its first member points back at
 * our platform device; accept it only when the chip, its single pwm and the pwm's back pointer
 * all agree and the pwm is held by the display driver.
 */
static struct pwm_device *find_pwm(struct panel *p)
{
	unsigned long *drv = dev_get_drvdata(p->dev);
	int i;

	if (!drv)
		return NULL;
	for (i = 0; i < 64; i++) {
		struct pwm_chip *c = (struct pwm_chip *)&drv[i];

		if (drv[i] != (unsigned long)p->dev)
			continue;
		if (c->npwm != 1 || !c->ops || !c->pwms || c->pwms[0].chip != c)
			continue;
		if (!c->pwms[0].label || strncmp(c->pwms[0].label, "qcom,dsi-display", 16))
			continue;
		return &c->pwms[0];
	}
	return NULL;
}

static int find_panel(struct panel *p, const char *name)
{
	const char *at = strrchr(name, '@');
	unsigned int sub;

	if (!at || kstrtouint(at + 1, 16, &p->base))
		return -EINVAL;
	p->dev = bus_find_device_by_name(&platform_bus_type, NULL, name);
	if (!p->dev) {
		pr_err("rgdds_bfi: no device %s\n", name);
		return -ENODEV;
	}
	p->map = p->dev->parent ? dev_get_regmap(p->dev->parent, NULL) : NULL;
	if (!p->map) {
		pr_err("rgdds_bfi: no regmap on the parent of %s\n", name);
		return -ENODEV;
	}
	if (rd(p, R_SUBTYPE, &sub) || (sub != SUBTYPE_PWM && sub != SUBTYPE_LPG)) {
		pr_err("rgdds_bfi: 0x%x is not a PWM/LPG channel (subtype 0x%x)\n", p->base, sub);
		return -ENODEV;
	}
	p->pwm = find_pwm(p);
	if (!p->pwm) {
		pr_err("rgdds_bfi: no pwm chip found in the driver data of %s\n", name);
		return -ENODEV;
	}
	pr_info("rgdds_bfi: %s = %s (subtype 0x%x, pwm %s)\n", p->name, name, sub, p->pwm->label);
	return 0;
}

static int __init bfi_init(void)
{
	int rc;

	if (mode > 1 || min_lit > 511 || comp > 1 || level > 3)
		return -EINVAL;
	rc = find_panel(&g_p[0], top_dev);
	rc = rc ?: find_panel(&g_p[1], bot_dev);
	if (rc)
		goto fail;
	g_kobj = kobject_create_and_add("rgdds_bfi", kernel_kobj);
	if (!g_kobj) {
		rc = -ENOMEM;
		goto fail;
	}
	rc = sysfs_create_group(g_kobj, &group);
	if (rc) {
		kobject_put(g_kobj);
		goto fail;
	}
	return 0;
fail:
	put_panels();
	return rc;
}

static void __exit bfi_exit(void)
{
	int i;

	sysfs_remove_group(g_kobj, &group);
	kobject_put(g_kobj);
	mutex_lock(&g_lock);
	/* always: an earlier enable=0 or a stray gate may have left anything in the registers */
	for (i = 0; i < 2; i++)
		restore(&g_p[i]);
	g_on = false;
	mutex_unlock(&g_lock);
	put_panels();
}

module_init(bfi_init);
module_exit(bfi_exit);
MODULE_DESCRIPTION("RG DDS frame-locked backlight strobe probe (both panels)");
MODULE_LICENSE("GPL");
