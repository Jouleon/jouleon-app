"""Digital PI voltage controller for a buck converter, closed loop with Jouleon.

Every PWM period is one call of transient_simulate; the state (capacitor voltage, inductor
current) is carried over. The controller samples at the period start and sets the duty cycle
of the next period (one period of computation delay, like a microcontroller). The sample at
the period start sees the valley of the inductor current, not its mean value.

Needs Python 3.15 and the jouleon wheel of the release: python pi_buck.py
"""
import sys
import time

import jouleon

V_IN, F_SW, L, C = 48.0, 200e3, 4.7e-6, 200e-6     # V, Hz, H, F
# Slow on purpose: a larger KP or KI makes the LC filter ring at about 6 kHz (try 0.008 and 60).
V_REF, KP, KI = 12.0, 0.002, 40.0                  # V, 1/V, 1/(V*s)
T = 1.0 / F_SW


class PiController:
    """Here goes your own control code."""

    def __init__(self):
        self.integral = 0.0

    def step(self, v_out, i_l):
        e = V_REF - v_out
        self.integral = min(max(self.integral + KI * T * e, 0.0), 0.9)
        return min(max(self.integral + KP * e, 0.02), 0.9)


def period(duty, v_c, i_l, r_load):
    gate = {"f_sw": F_SW, "duty": duty, "t_dead": 50e-9}
    r = jouleon.transient_simulate(
        circuit={"elements": [
            {"kind": "voltage_source", "name": "Vin", "nodes": ["in", "0"], "v": V_IN},
            {"kind": "switch", "name": "HS", "nodes": ["in", "sw"], "r_on": 3e-3, "gate": gate},
            {"kind": "switch", "name": "LS", "nodes": ["sw", "0"], "r_on": 3e-3,
             "gate": {**gate, "complementary": True}},
            {"kind": "diode", "name": "D", "nodes": ["0", "sw"], "r_on": 3e-3, "v_f0": 0.8},
            {"kind": "inductor", "name": "L", "nodes": ["sw", "x"], "l": L, "i0": i_l},
            {"kind": "resistor", "name": "RL", "nodes": ["x", "out"], "r": 2e-3},
            {"kind": "capacitor", "name": "C", "nodes": ["out", "0"], "c": C, "v0": v_c},
            {"kind": "resistor", "name": "Load", "nodes": ["out", "0"], "r": r_load},
        ]},
        t_stop=T, dt_max=T / 50)
    return r["final_state"]["C"], r["final_state"]["L"]


def main(n=2000):
    ctrl, v, i, duty = PiController(), 0.0, 0.0, 0.02
    t0 = time.perf_counter()
    for k in range(n):
        r_load = 1.2 if k < n // 2 else 0.6        # load step 10 A -> 20 A
        next_duty = ctrl.step(v, i)
        v, i = period(duty, v, i, r_load)
        duty = next_duty
        if k % (n // 20) == n // 20 - 1 or k in (n // 2 + 3, n // 2 + 10):
            print(f"t = {(k + 1) * T * 1e3:6.3f} ms  v_out = {v:7.3f} V  i_L = {i:7.2f} A  D = {duty:.4f}")
    print(f"{n} periods in {time.perf_counter() - t0:.2f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
