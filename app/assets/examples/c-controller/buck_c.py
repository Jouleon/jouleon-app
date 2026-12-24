"""Buck converter in Jouleon, closed loop with a controller written in C.

1. Build pi_controller.c (commands at the top of that file).
2. python buck_c.py        (Python 3.15, the jouleon wheel of the release, both files and
                            pi_buck.py in one folder)

The converter comes from pi_buck.py: one call of transient_simulate per PWM period. The C code
samples at the period start and sets the duty cycle of the next period.
"""
import ctypes
import pathlib
import sys

import pi_buck


class ControllerState(ctypes.Structure):
    """Same fields in the same order as controller_t in pi_controller.c."""

    _fields_ = [(name, ctypes.c_double) for name in ("v_ref", "kp", "ki", "t_s", "integral")]


class CController:
    def __init__(self):
        name = "pi_controller.dll" if sys.platform == "win32" else "pi_controller.so"
        path = pathlib.Path(__file__).resolve().parent / name
        try:
            self.lib = ctypes.CDLL(str(path))
        except OSError as e:
            sys.exit(f"{name} cannot be loaded: {e}\nBuild it first, for the same 64-bit system as "
                     "Python (commands at the top of pi_controller.c).")
        self.lib.controller_step.argtypes = [
            ctypes.POINTER(ControllerState), ctypes.c_double, ctypes.c_double]
        self.lib.controller_step.restype = ctypes.c_double
        self.state = ControllerState(pi_buck.V_REF, pi_buck.KP, pi_buck.KI, pi_buck.T, 0.0)

    def step(self, v_out, i_l):
        return self.lib.controller_step(ctypes.byref(self.state), v_out, i_l)


if __name__ == "__main__":
    pi_buck.PiController = CController
    pi_buck.main()
