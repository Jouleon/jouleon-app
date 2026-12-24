/* Digital PI voltage controller, called once per PWM period by buck_c.py.
 *
 * Replace the body of controller_step() with your own firmware code. Keep the state in the
 * struct (not in static variables), then several simulations can run side by side.
 *
 * Build:
 *   Linux:            gcc -O2 -shared -fPIC -o pi_controller.so pi_controller.c
 *   Windows (MinGW):  gcc -O2 -shared -o pi_controller.dll pi_controller.c   (MinGW-w64, 64-bit)
 *   Windows (MSVC):   cl /O2 /LD pi_controller.c        (in the "x64 Native Tools" prompt)
 */
#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT
#endif

typedef struct {
    double v_ref;    /* set point in V */
    double kp;       /* proportional gain in 1/V */
    double ki;       /* integral gain in 1/(V s) */
    double t_s;      /* sampling period in s */
    double integral; /* integrator state = duty cycle (1) */
} controller_t;

static double clamp(double x, double lo, double hi)
{
    return x < lo ? lo : (x > hi ? hi : x);
}

/* v_out: sampled output voltage in V, i_l: sampled inductor current in A.
 * Returns the duty cycle of the next PWM period (0.02 ... 0.9). */
EXPORT double controller_step(controller_t *c, double v_out, double i_l)
{
    double e = c->v_ref - v_out;
    (void)i_l; /* not used by this voltage controller; use it for current control */
    c->integral = clamp(c->integral + c->ki * c->t_s * e, 0.0, 0.9);
    return clamp(c->integral + c->kp * e, 0.02, 0.9);
}
