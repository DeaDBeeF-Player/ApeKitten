/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRCassowary.h — Self-contained incremental Cassowary linear constraint solver.
 *
 * Single-header C99 implementation. Define CR_CASSOWARY_IMPLEMENTATION in one
 * translation unit before including this header.
 *
 * Supports:
 *   - Equalities (==) and inequalities (<=, >=)
 *   - Arbitrary linear combinations (multipliers, constants, multi-variable sums)
 *   - Required constraints (strength >= CR_REQUIRED) and continuous soft
 *     priorities (0 < strength < CR_REQUIRED, e.g. AppKit 1..999)
 *   - Incremental constraint addition & removal
 *   - Edit variables with fast dual-simplex value suggestions
 */

#ifndef APEKITTEN_APPKIT_CASSOWARY_H
#define APEKITTEN_APPKIT_CASSOWARY_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct cr_solver cr_solver_t;
typedef uint32_t cr_var_t;
typedef uint32_t cr_cons_t;

typedef enum {
    CR_LE = -1, /* expr <= 0 */
    CR_EQ =  0, /* expr == 0 */
    CR_GE =  1  /* expr >= 0 */
} cr_rel_t;

typedef struct {
    cr_var_t var;
    double coeff;
} cr_term_t;

#define CR_REQUIRED 1000.0
#define CR_STRONG    750.0
#define CR_MEDIUM    500.0
#define CR_WEAK      250.0

cr_solver_t *cr_solver_new(void);
void cr_solver_free(cr_solver_t *s);
void cr_solver_reset(cr_solver_t *s);

cr_var_t cr_var_new(cr_solver_t *s);
double cr_var_value(const cr_solver_t *s, cr_var_t v);

/* Adds constraint: sum(terms[i].coeff * terms[i].var) + constant <rel> 0.
 * Returns 0 on success, -1 if a required constraint is unsatisfiable. */
int cr_add_constraint(cr_solver_t *s,
                      const cr_term_t *terms, int nterms,
                      double constant, cr_rel_t rel, double strength,
                      cr_cons_t *out_cons);

void cr_remove_constraint(cr_solver_t *s, cr_cons_t cons);

/* Edit variables (for fast re-solving when a root dimension or guide changes). */
int cr_add_edit_var(cr_solver_t *s, cr_var_t v, double strength);
void cr_suggest_value(cr_solver_t *s, cr_var_t v, double value);
void cr_remove_edit_var(cr_solver_t *s, cr_var_t v);

#ifdef __cplusplus
}
#endif

#endif /* APEKITTEN_APPKIT_CASSOWARY_H */

#ifdef CR_CASSOWARY_IMPLEMENTATION

#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <float.h>

#define CR_EPS 1e-8
#define CR_MAX_SIMPLEX_ITERS 20000

enum {
    CR_SYM_INVALID  = 0,
    CR_SYM_EXTERNAL = 1,
    CR_SYM_SLACK    = 2,
    CR_SYM_ERROR    = 3,
    CR_SYM_DUMMY    = 4
};

typedef struct {
    uint32_t sym;
    double coeff;
} cr_cell_t;

typedef struct {
    double constant;
    cr_cell_t *cells;
    int count;
    int cap;
    /* Only the rows of the objective, which get a cell for almost every soft constraint, have an index: the place of
       each symbol's cell, counted from 1, 0 for a symbol without one. In the other rows, which are short, a cell is
       looked for (index NULL). */
    int *index;
    uint32_t index_cap;
} cr_row_t;

typedef struct {
    uint32_t marker;
    uint32_t other;
    double priority; /* 0 for a required constraint */
    uint8_t active;
} cr_cons_rec_t;

typedef struct {
    cr_var_t var;
    cr_cons_t cons;
    double prev_constant;
    uint8_t active;
} cr_edit_rec_t;

struct cr_solver {
    uint8_t *sym_types;
    cr_row_t **rows;
    uint32_t sym_count;
    uint32_t sym_cap;

    /* The objective has one row for each priority in use, highest first. They are compared in that order, so a
       priority outweighs any number of lower ones, as in Auto Layout. */
    cr_row_t **objective;
    double *priorities;
    int level_count;
    int level_cap;

    uint32_t *infeasible;
    int infeasible_count;
    int infeasible_cap;

    cr_cons_rec_t *cons;
    uint32_t cons_count;
    uint32_t cons_cap;

    cr_edit_rec_t *edits;
    int edit_count;
    int edit_cap;
};

static inline int cr_near_zero(double v) {
    return fabs(v) < CR_EPS;
}

static double cr_clamp_priority(double strength) {
    if (strength < 0.01) return 0.01;
    if (strength > 999.99) return 999.99;
    return strength;
}

/* --- Sparse row operations --- */

static cr_row_t *cr_row_new(double constant) {
    cr_row_t *r = (cr_row_t *)calloc(1, sizeof(cr_row_t));
    if (r) r->constant = constant;
    return r;
}

static void cr_row_free(cr_row_t *r) {
    if (!r) return;
    free(r->cells);
    free(r->index);
    free(r);
}

/* Makes room for the symbol in the row's index. Without memory for it the row goes on without an index. */
static void cr_row_index_reserve(cr_row_t *r, uint32_t sym) {
    if (sym < r->index_cap) return;
    uint32_t ncap = r->index_cap ? r->index_cap * 2 : 64;
    if (ncap <= sym) ncap = sym + 1;
    int *ni = (int *)realloc(r->index, (size_t)ncap * sizeof(int));
    if (!ni) {
        free(r->index);
        r->index = NULL;
        r->index_cap = 0;
        return;
    }
    memset(ni + r->index_cap, 0, (size_t)(ncap - r->index_cap) * sizeof(int));
    r->index = ni;
    r->index_cap = ncap;
}

/* The place of the symbol's cell in the row, -1 if there is none */
static inline int cr_row_find(const cr_row_t *r, uint32_t sym) {
    if (r->index) return sym < r->index_cap ? r->index[sym] - 1 : -1;
    for (int i = 0; i < r->count; i++) {
        if (r->cells[i].sym == sym) return i;
    }
    return -1;
}

/* Takes a cell out of the row: the last one gets its place */
static inline void cr_row_drop(cr_row_t *r, int i) {
    if (r->index) {
        r->index[r->cells[r->count - 1].sym] = i + 1;
        r->index[r->cells[i].sym] = 0;
    }
    r->cells[i] = r->cells[--r->count];
}

/* (the copy has no index) */
static cr_row_t *cr_row_clone(const cr_row_t *src) {
    cr_row_t *r = cr_row_new(src->constant);
    if (!r) return NULL;
    if (src->count > 0) {
        r->cells = (cr_cell_t *)malloc((size_t)src->count * sizeof(cr_cell_t));
        if (!r->cells) {
            free(r);
            return NULL;
        }
        memcpy(r->cells, src->cells, (size_t)src->count * sizeof(cr_cell_t));
        r->count = src->count;
        r->cap = src->count;
    }
    return r;
}

static double cr_row_coeff(const cr_row_t *r, uint32_t sym) {
    if (!r) return 0.0;
    int i = cr_row_find(r, sym);
    return i >= 0 ? r->cells[i].coeff : 0.0;
}

static void cr_row_add_cell(cr_row_t *r, uint32_t sym, double coeff) {
    if (cr_near_zero(coeff)) return;
    int i = cr_row_find(r, sym);
    if (i >= 0) {
        double nv = r->cells[i].coeff + coeff;
        if (cr_near_zero(nv)) {
            cr_row_drop(r, i);
        } else {
            r->cells[i].coeff = nv;
        }
        return;
    }
    if (r->count == r->cap) {
        int ncap = r->cap ? r->cap * 2 : 8;
        cr_cell_t *nc = (cr_cell_t *)realloc(r->cells, (size_t)ncap * sizeof(cr_cell_t));
        if (!nc) return;
        r->cells = nc;
        r->cap = ncap;
    }
    r->cells[r->count].sym = sym;
    r->cells[r->count].coeff = coeff;
    r->count++;
    if (r->index) cr_row_index_reserve(r, sym);
    if (r->index) r->index[sym] = r->count;
}

static void cr_row_remove_cell(cr_row_t *r, uint32_t sym) {
    if (!r) return;
    int i = cr_row_find(r, sym);
    if (i >= 0) cr_row_drop(r, i);
}

static void cr_row_negate(cr_row_t *r) {
    r->constant = -r->constant;
    for (int i = 0; i < r->count; i++) {
        r->cells[i].coeff = -r->cells[i].coeff;
    }
}

static void cr_row_add_row(cr_row_t *dst, const cr_row_t *src, double mult) {
    dst->constant += src->constant * mult;
    for (int i = 0; i < src->count; i++) {
        cr_row_add_cell(dst, src->cells[i].sym, src->cells[i].coeff * mult);
    }
}

static void cr_row_solve_for(cr_row_t *r, uint32_t sym) {
    double coeff = 0.0;
    int at = cr_row_find(r, sym);
    if (at >= 0) {
        coeff = r->cells[at].coeff;
        cr_row_drop(r, at);
    }
    if (cr_near_zero(coeff)) return;
    double inv = -1.0 / coeff;
    r->constant *= inv;
    for (int i = 0; i < r->count; i++) {
        r->cells[i].coeff *= inv;
    }
}

static void cr_row_solve_for_pair(cr_row_t *r, uint32_t lhs, uint32_t rhs) {
    cr_row_add_cell(r, lhs, -1.0);
    cr_row_solve_for(r, rhs);
}

static void cr_row_replace_cell(cr_row_t *r, int i, const cr_row_t *other) {
    double coeff = r->cells[i].coeff;
    cr_row_drop(r, i);
    cr_row_add_row(r, other, coeff);
}

/* (inline: it is called for every row, and most do not have the symbol) */
static inline void cr_row_substitute(cr_row_t *r, uint32_t sym, const cr_row_t *other) {
    int i = cr_row_find(r, sym);
    if (i >= 0) cr_row_replace_cell(r, i, other);
}

/* --- Solver internals --- */

/* The objective row of a priority, made when first used; NULL when out of memory */
static cr_row_t *cr_level(cr_solver_t *s, double priority) {
    int at = 0;
    while (at < s->level_count && s->priorities[at] > priority) at++;
    if (at < s->level_count && s->priorities[at] == priority) return s->objective[at];
    if (s->level_count == s->level_cap) {
        int ncap = s->level_cap ? s->level_cap * 2 : 16;
        cr_row_t **no = (cr_row_t **)realloc(s->objective, (size_t)ncap * sizeof(cr_row_t *));
        if (!no) return NULL;
        s->objective = no;
        double *np = (double *)realloc(s->priorities, (size_t)ncap * sizeof(double));
        if (!np) return NULL;
        s->priorities = np;
        s->level_cap = ncap;
    }
    cr_row_t *row = cr_row_new(0.0);
    if (!row) return NULL;
    cr_row_index_reserve(row, s->sym_count);
    memmove(s->objective + at + 1, s->objective + at, (size_t)(s->level_count - at) * sizeof(cr_row_t *));
    memmove(s->priorities + at + 1, s->priorities + at, (size_t)(s->level_count - at) * sizeof(double));
    s->objective[at] = row;
    s->priorities[at] = priority;
    s->level_count++;
    return row;
}

static void cr_objective_substitute(cr_solver_t *s, uint32_t sym, const cr_row_t *row) {
    for (int k = 0; k < s->level_count; k++) {
        cr_row_substitute(s->objective[k], sym, row);
    }
}

/* The sign of a symbol's coefficient in an objective: that of its highest level that is not zero */
static int cr_objective_sign(cr_row_t *const *levels, int count, uint32_t sym) {
    for (int k = 0; k < count; k++) {
        double c = cr_row_coeff(levels[k], sym);
        if (c > CR_EPS) return 1;
        if (c < -CR_EPS) return -1;
    }
    return 0;
}

static uint32_t cr_sym_new(cr_solver_t *s, uint8_t type) {
    if (s->sym_count + 1 >= s->sym_cap) {
        uint32_t ncap = s->sym_cap ? s->sym_cap * 2 : 64;
        uint8_t *nt = (uint8_t *)realloc(s->sym_types, (size_t)ncap * sizeof(uint8_t));
        cr_row_t **nr = (cr_row_t **)realloc(s->rows, (size_t)ncap * sizeof(cr_row_t *));
        if (!nt || !nr) return 0;
        memset(nt + s->sym_cap, 0, (size_t)(ncap - s->sym_cap) * sizeof(uint8_t));
        memset(nr + s->sym_cap, 0, (size_t)(ncap - s->sym_cap) * sizeof(cr_row_t *));
        s->sym_types = nt;
        s->rows = nr;
        s->sym_cap = ncap;
    }
    uint32_t id = ++s->sym_count;
    s->sym_types[id] = type;
    s->rows[id] = NULL;
    return id;
}

static void cr_push_infeasible(cr_solver_t *s, uint32_t sym) {
    if (s->infeasible_count == s->infeasible_cap) {
        int ncap = s->infeasible_cap ? s->infeasible_cap * 2 : 16;
        uint32_t *ni = (uint32_t *)realloc(s->infeasible, (size_t)ncap * sizeof(uint32_t));
        if (!ni) return;
        s->infeasible = ni;
        s->infeasible_cap = ncap;
    }
    s->infeasible[s->infeasible_count++] = sym;
}

static void cr_substitute_all(cr_solver_t *s, uint32_t sym, const cr_row_t *row) {
    for (uint32_t i = 1; i <= s->sym_count; i++) {
        cr_row_t *r = s->rows[i];
        if (!r) continue;
        cr_row_substitute(r, sym, row);
        if (s->sym_types[i] != CR_SYM_EXTERNAL && r->constant < -CR_EPS) {
            cr_push_infeasible(s, i);
        }
    }
    cr_objective_substitute(s, sym, row);
}

static void cr_pivot(cr_solver_t *s, uint32_t leaving, uint32_t entering) {
    cr_row_t *row = s->rows[leaving];
    s->rows[leaving] = NULL;
    cr_row_solve_for_pair(row, leaving, entering);
    cr_substitute_all(s, entering, row);
    s->rows[entering] = row;
}

/* Primal simplex: minimize objective subject to restricted vars >= 0. */
/* `extra` is the objective of an artificial variable, or NULL to minimize the priorities' objective. */
static void cr_optimize(cr_solver_t *s, cr_row_t *extra) {
    for (int iter = 0; iter < CR_MAX_SIMPLEX_ITERS; iter++) {
        uint32_t entering = 0;
        cr_row_t *const *levels = extra ? &extra : s->objective;
        int level_count = extra ? 1 : s->level_count;
        /* Bland's rule (smallest symbol ID with negative objective coeff) prevents cycling. */
        for (int k = 0; k < level_count; k++) {
            const cr_row_t *objective = levels[k];
            for (int i = 0; i < objective->count; i++) {
                uint32_t sym = objective->cells[i].sym;
                if (s->sym_types[sym] != CR_SYM_DUMMY && objective->cells[i].coeff < -CR_EPS &&
                    (entering == 0 || sym < entering) && cr_objective_sign(levels, level_count, sym) < 0) {
                    entering = sym;
                }
            }
        }
        if (entering == 0) return;

        uint32_t leaving = 0;
        double min_ratio = DBL_MAX;
        for (uint32_t i = 1; i <= s->sym_count; i++) {
            if (s->sym_types[i] == CR_SYM_EXTERNAL) continue;
            cr_row_t *r = s->rows[i];
            if (!r) continue;
            double c = cr_row_coeff(r, entering);
            if (c < -CR_EPS) {
                double ratio = -r->constant / c;
                if (ratio < min_ratio - CR_EPS ||
                    (fabs(ratio - min_ratio) <= CR_EPS && (leaving == 0 || i < leaving))) {
                    min_ratio = ratio;
                    leaving = i;
                }
            }
        }
        if (leaving == 0) return; /* unbounded */

        cr_row_t *row = s->rows[leaving];
        s->rows[leaving] = NULL;
        cr_row_solve_for_pair(row, leaving, entering);
        for (uint32_t i = 1; i <= s->sym_count; i++) {
            if (s->rows[i]) cr_row_substitute(s->rows[i], entering, row);
        }
        cr_objective_substitute(s, entering, row);
        if (extra) {
            cr_row_substitute(extra, entering, row);
        }
        s->rows[entering] = row;
    }
}

/* Dual simplex: restore primal feasibility after edit variable updates. */
static void cr_dual_optimize(cr_solver_t *s) {
    int iter = 0;
    while (s->infeasible_count > 0 && iter++ < CR_MAX_SIMPLEX_ITERS) {
        uint32_t leaving = s->infeasible[--s->infeasible_count];
        cr_row_t *row = s->rows[leaving];
        if (!row || row->constant >= -CR_EPS) continue;

        /* The smallest objective coefficient per unit, compared level by level */
        uint32_t entering = 0;
        double best = 0.0;
        for (int i = 0; i < row->count; i++) {
            uint32_t sym = row->cells[i].sym;
            double c = row->cells[i].coeff;
            if (s->sym_types[sym] == CR_SYM_DUMMY || c <= CR_EPS) continue;
            int order = entering ? 0 : -1;
            for (int k = 0; order == 0 && k < s->level_count; k++) {
                double diff = cr_row_coeff(s->objective[k], sym) / c - cr_row_coeff(s->objective[k], entering) / best;
                if (diff < -CR_EPS) order = -1;
                else if (diff > CR_EPS) order = 1;
            }
            if (order < 0 || (order == 0 && sym < entering)) {
                entering = sym;
                best = c;
            }
        }
        if (entering == 0) continue;

        cr_pivot(s, leaving, entering);
    }
    s->infeasible_count = 0;
}

static uint32_t cr_choose_subject(cr_solver_t *s, const cr_row_t *expr,
                                  uint32_t marker, uint32_t other) {
    for (int i = 0; i < expr->count; i++) {
        uint32_t sym = expr->cells[i].sym;
        if (s->sym_types[sym] == CR_SYM_EXTERNAL) return sym;
    }
    if (marker && (s->sym_types[marker] == CR_SYM_SLACK || s->sym_types[marker] == CR_SYM_ERROR)) {
        if (cr_row_coeff(expr, marker) < -CR_EPS) return marker;
    }
    if (other && (s->sym_types[other] == CR_SYM_SLACK || s->sym_types[other] == CR_SYM_ERROR)) {
        if (cr_row_coeff(expr, other) < -CR_EPS) return other;
    }
    return 0;
}

static int cr_all_dummies(cr_solver_t *s, const cr_row_t *expr) {
    for (int i = 0; i < expr->count; i++) {
        if (s->sym_types[expr->cells[i].sym] != CR_SYM_DUMMY) return 0;
    }
    return 1;
}

static int cr_add_with_artificial_variable(cr_solver_t *s, const cr_row_t *expr) {
    uint32_t art = cr_sym_new(s, CR_SYM_SLACK);
    if (!art) return -1;

    s->rows[art] = cr_row_clone(expr);
    cr_row_t *art_obj = cr_row_clone(expr);
    if (!s->rows[art] || !art_obj) {
        cr_row_free(s->rows[art]);
        s->rows[art] = NULL;
        cr_row_free(art_obj);
        return -1;
    }

    cr_optimize(s, art_obj);
    int ok = cr_near_zero(art_obj->constant);
    cr_row_free(art_obj);

    if (s->rows[art]) {
        cr_row_t *row = s->rows[art];
        if (row->count == 0) {
            cr_row_free(row);
            s->rows[art] = NULL;
        } else {
            uint32_t entering = 0;
            for (int i = 0; i < row->count; i++) {
                uint32_t sym = row->cells[i].sym;
                if (s->sym_types[sym] == CR_SYM_SLACK || s->sym_types[sym] == CR_SYM_ERROR) {
                    entering = sym;
                    break;
                }
            }
            if (!entering) {
                for (int i = 0; i < row->count; i++) {
                    uint32_t sym = row->cells[i].sym;
                    if (s->sym_types[sym] == CR_SYM_EXTERNAL) {
                        entering = sym;
                        break;
                    }
                }
            }
            if (entering) {
                cr_pivot(s, art, entering);
            } else {
                cr_row_free(row);
                s->rows[art] = NULL;
            }
        }
    }

    for (uint32_t i = 1; i <= s->sym_count; i++) {
        if (s->rows[i]) cr_row_remove_cell(s->rows[i], art);
    }
    for (int k = 0; k < s->level_count; k++) {
        cr_row_remove_cell(s->objective[k], art);
    }

    return ok ? 0 : -1;
}

static uint32_t cr_get_marker_leaving_row(cr_solver_t *s, uint32_t marker) {
    double r1 = DBL_MAX, r2 = DBL_MAX;
    uint32_t first = 0, second = 0, third = 0;

    for (uint32_t i = 1; i <= s->sym_count; i++) {
        cr_row_t *r = s->rows[i];
        if (!r) continue;
        double c = cr_row_coeff(r, marker);
        if (cr_near_zero(c)) continue;
        if (s->sym_types[i] == CR_SYM_EXTERNAL) {
            third = i;
        } else if (c < 0.0) {
            double ratio = -r->constant / c;
            if (ratio < r1) {
                r1 = ratio;
                first = i;
            }
        } else {
            double ratio = r->constant / c;
            if (ratio < r2) {
                r2 = ratio;
                second = i;
            }
        }
    }
    if (first) return first;
    if (second) return second;
    return third;
}

/* --- Public API --- */

cr_solver_t *cr_solver_new(void) {
    return (cr_solver_t *)calloc(1, sizeof(cr_solver_t));
}

static void cr_levels_free(cr_solver_t *s) {
    for (int k = 0; k < s->level_count; k++) {
        cr_row_free(s->objective[k]);
    }
    s->level_count = 0;
}

void cr_solver_reset(cr_solver_t *s) {
    if (!s) return;
    for (uint32_t i = 1; i <= s->sym_count; i++) {
        if (s->rows[i]) {
            cr_row_free(s->rows[i]);
            s->rows[i] = NULL;
        }
    }
    s->sym_count = 0;
    cr_levels_free(s);
    s->infeasible_count = 0;
    s->cons_count = 0;
    s->edit_count = 0;
}

void cr_solver_free(cr_solver_t *s) {
    if (!s) return;
    for (uint32_t i = 1; i <= s->sym_count; i++) {
        cr_row_free(s->rows[i]);
    }
    free(s->rows);
    free(s->sym_types);
    cr_levels_free(s);
    free(s->objective);
    free(s->priorities);
    free(s->infeasible);
    free(s->cons);
    free(s->edits);
    free(s);
}

cr_var_t cr_var_new(cr_solver_t *s) {
    if (!s) return 0;
    return cr_sym_new(s, CR_SYM_EXTERNAL);
}

double cr_var_value(const cr_solver_t *s, cr_var_t v) {
    if (!s || v == 0 || v > s->sym_count) return 0.0;
    cr_row_t *r = s->rows[v];
    return r ? r->constant : 0.0;
}

static cr_cons_t cr_cons_alloc(cr_solver_t *s, uint32_t marker, uint32_t other, double priority) {
    if (s->cons_count + 1 >= s->cons_cap) {
        uint32_t ncap = s->cons_cap ? s->cons_cap * 2 : 64;
        cr_cons_rec_t *nc = (cr_cons_rec_t *)realloc(s->cons, (size_t)ncap * sizeof(cr_cons_rec_t));
        if (!nc) return 0;
        memset(nc + s->cons_cap, 0, (size_t)(ncap - s->cons_cap) * sizeof(cr_cons_rec_t));
        s->cons = nc;
        s->cons_cap = ncap;
    }
    cr_cons_t id = ++s->cons_count;
    s->cons[id].marker = marker;
    s->cons[id].other = other;
    s->cons[id].priority = priority;
    s->cons[id].active = 1;
    return id;
}

/* Adds an error symbol to the objective of its priority (sign -1 takes it out again) */
static void cr_add_error_to_objective(cr_solver_t *s, uint32_t sym, double priority, double sign) {
    cr_row_t *level = cr_level(s, priority);
    if (!level) return;
    if (s->rows[sym]) {
        cr_row_add_row(level, s->rows[sym], sign);
    } else {
        cr_row_add_cell(level, sym, sign);
    }
}

int cr_add_constraint(cr_solver_t *s,
                      const cr_term_t *terms, int nterms,
                      double constant, cr_rel_t rel, double strength,
                      cr_cons_t *out_cons) {
    if (!s) return -1;
    if (out_cons) *out_cons = 0;

    cr_row_t *expr = cr_row_new(constant);
    if (!expr) return -1;

    for (int i = 0; i < nterms; i++) {
        uint32_t v = terms[i].var;
        double c = terms[i].coeff;
        if (v == 0 || v > s->sym_count || cr_near_zero(c)) continue;
        if (s->rows[v]) {
            cr_row_add_row(expr, s->rows[v], c);
        } else {
            cr_row_add_cell(expr, v, c);
        }
    }

    int required = (strength >= CR_REQUIRED);
    double priority = required ? 0.0 : cr_clamp_priority(strength);
    uint32_t marker = 0, other = 0;

    if (rel == CR_EQ) {
        if (required) {
            marker = cr_sym_new(s, CR_SYM_DUMMY);
            cr_row_add_cell(expr, marker, 1.0);
        } else {
            uint32_t eplus = cr_sym_new(s, CR_SYM_ERROR);
            uint32_t eminus = cr_sym_new(s, CR_SYM_ERROR);
            marker = eplus;
            other = eminus;
            cr_row_add_cell(expr, eplus, 1.0);
            cr_row_add_cell(expr, eminus, -1.0);
            cr_add_error_to_objective(s, eplus, priority, 1.0);
            cr_add_error_to_objective(s, eminus, priority, 1.0);
        }
    } else {
        /* CR_LE: expr + slack == 0; CR_GE: -expr + slack == 0 */
        if (rel == CR_GE) {
            cr_row_negate(expr);
        }
        uint32_t slack = cr_sym_new(s, CR_SYM_SLACK);
        marker = slack;
        cr_row_add_cell(expr, slack, 1.0);
        if (!required) {
            uint32_t eminus = cr_sym_new(s, CR_SYM_ERROR);
            other = eminus;
            cr_row_add_cell(expr, eminus, -1.0);
            cr_add_error_to_objective(s, eminus, priority, 1.0);
        }
    }

    /* Ensure non-negative constant so slack/dummy starts feasible when possible. */
    if (expr->constant < 0.0) {
        cr_row_negate(expr);
    }

    cr_cons_t cid = cr_cons_alloc(s, marker, other, priority);
    uint32_t subject = cr_choose_subject(s, expr, marker, other);

    if (subject == 0 && cr_all_dummies(s, expr)) {
        if (!cr_near_zero(expr->constant)) {
            cr_row_free(expr);
            s->cons[cid].active = 0;
            return -1;
        }
        subject = marker;
    }

    if (subject == 0) {
        if (cr_add_with_artificial_variable(s, expr) != 0) {
            cr_row_free(expr);
            cr_remove_constraint(s, cid);
            return -1;
        }
        cr_row_free(expr);
    } else {
        cr_row_solve_for(expr, subject);
        cr_substitute_all(s, subject, expr);
        s->rows[subject] = expr;
    }

    cr_optimize(s, NULL);
    if (out_cons) *out_cons = cid;
    return 0;
}

void cr_remove_constraint(cr_solver_t *s, cr_cons_t cons) {
    if (!s || cons == 0 || cons > s->cons_count) return;
    cr_cons_rec_t *rec = &s->cons[cons];
    if (!rec->active) return;
    rec->active = 0;

    if (rec->priority > 0.0) {
        if (rec->marker && s->sym_types[rec->marker] == CR_SYM_ERROR) {
            cr_add_error_to_objective(s, rec->marker, rec->priority, -1.0);
        }
        if (rec->other && s->sym_types[rec->other] == CR_SYM_ERROR) {
            cr_add_error_to_objective(s, rec->other, rec->priority, -1.0);
        }
    }

    uint32_t marker = rec->marker;
    if (s->rows[marker]) {
        cr_row_free(s->rows[marker]);
        s->rows[marker] = NULL;
    } else {
        uint32_t leaving = cr_get_marker_leaving_row(s, marker);
        if (leaving) {
            cr_row_t *row = s->rows[leaving];
            s->rows[leaving] = NULL;
            cr_row_solve_for_pair(row, leaving, marker);
            cr_substitute_all(s, marker, row);
            cr_row_free(row);
        }
    }

    cr_optimize(s, NULL);
}

int cr_add_edit_var(cr_solver_t *s, cr_var_t v, double strength) {
    if (!s || v == 0 || v > s->sym_count) return -1;
    if (strength >= CR_REQUIRED) strength = 999.0; /* edit vars must be soft */
    for (int i = 0; i < s->edit_count; i++) {
        if (s->edits[i].active && s->edits[i].var == v) return 0;
    }
    cr_term_t term = { v, 1.0 };
    cr_cons_t cid = 0;
    if (cr_add_constraint(s, &term, 1, 0.0, CR_EQ, strength, &cid) != 0) {
        return -1;
    }
    if (s->edit_count == s->edit_cap) {
        int ncap = s->edit_cap ? s->edit_cap * 2 : 8;
        cr_edit_rec_t *ne = (cr_edit_rec_t *)realloc(s->edits, (size_t)ncap * sizeof(cr_edit_rec_t));
        if (!ne) {
            cr_remove_constraint(s, cid);
            return -1;
        }
        s->edits = ne;
        s->edit_cap = ncap;
    }
    s->edits[s->edit_count].var = v;
    s->edits[s->edit_count].cons = cid;
    s->edits[s->edit_count].prev_constant = 0.0;
    s->edits[s->edit_count].active = 1;
    s->edit_count++;
    return 0;
}

void cr_suggest_value(cr_solver_t *s, cr_var_t v, double value) {
    if (!s) return;
    cr_edit_rec_t *edit = NULL;
    for (int i = 0; i < s->edit_count; i++) {
        if (s->edits[i].active && s->edits[i].var == v) {
            edit = &s->edits[i];
            break;
        }
    }
    if (!edit) return;
    double delta = value - edit->prev_constant;
    if (cr_near_zero(delta)) return;
    edit->prev_constant = value;

    cr_cons_rec_t *rec = &s->cons[edit->cons];
    uint32_t eplus = rec->marker;
    uint32_t eminus = rec->other;

    if (s->rows[eplus]) {
        s->rows[eplus]->constant += delta;
        if (s->rows[eplus]->constant < -CR_EPS) cr_push_infeasible(s, eplus);
    } else if (s->rows[eminus]) {
        s->rows[eminus]->constant -= delta;
        if (s->rows[eminus]->constant < -CR_EPS) cr_push_infeasible(s, eminus);
    } else {
        for (uint32_t i = 1; i <= s->sym_count; i++) {
            cr_row_t *r = s->rows[i];
            if (!r) continue;
            double c = cr_row_coeff(r, eplus);
            if (!cr_near_zero(c)) {
                r->constant -= c * delta;
                if (s->sym_types[i] != CR_SYM_EXTERNAL && r->constant < -CR_EPS) {
                    cr_push_infeasible(s, i);
                }
            }
        }
    }
    cr_dual_optimize(s);
}

void cr_remove_edit_var(cr_solver_t *s, cr_var_t v) {
    if (!s) return;
    for (int i = 0; i < s->edit_count; i++) {
        if (s->edits[i].active && s->edits[i].var == v) {
            s->edits[i].active = 0;
            cr_remove_constraint(s, s->edits[i].cons);
            return;
        }
    }
}

#endif /* CR_CASSOWARY_IMPLEMENTATION */
