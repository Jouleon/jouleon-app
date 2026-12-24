# Digital controller in C, closed loop with Jouleon

A buck converter 48 V to 12 V (200 kHz, 4.7 µH, 200 µF) with a PI voltage controller written in
C. The load steps from 10 A to 20 A. Put your own firmware code into `controller_step()` of
`pi_controller.c`.

| File | Content |
|---|---|
| `pi_controller.c` | the controller: called once per PWM period, returns the duty cycle |
| `buck_c.py` | loads the compiled controller (`ctypes`) and runs the simulation with it |
| `pi_buck.py` | the converter, and the same controller in Python (runs without a C compiler) |

1. Install Python 3.15 and the `jouleon` wheel for your system from the
   [Jouleon release](https://github.com/jouleon/jouleon/releases):
   `python -m pip install jouleon-<version>-<system>.whl`
2. Build the controller in this folder:
   - Linux: `gcc -O2 -shared -fPIC -o pi_controller.so pi_controller.c`
   - Windows (MinGW-w64, 64-bit like Python): `gcc -O2 -shared -o pi_controller.dll pi_controller.c`
   - Windows (MSVC, "x64 Native Tools" prompt): `cl /O2 /LD pi_controller.c`
3. Run it: `python buck_c.py`

Each PWM period is one call of `transient_simulate`; the capacitor voltage and the inductor
current are carried over. The controller samples at the start of a period and sets the duty cycle
of the next one. The C code runs as native code with your rights, so only run code you trust.

In the Jouleon app a controller can also be written as a script, without Python and C: open the
example "Controlled buck 48 V → 12 V with a load step".
