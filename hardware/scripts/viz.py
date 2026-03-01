import serial
import matplotlib.pyplot as plt
import numpy as np
from matplotlib.animation import FuncAnimation

# --- Configuration ---
SERIAL_PORT = 'COM3'  # Update to your port
BAUD_RATE = 115200

try:
    ser = serial.Serial(SERIAL_PORT, BAUD_RATE, timeout=0.05)
except Exception as e:
    print(f"Error: {e}")
    exit()

fig = plt.figure(figsize=(12, 6), facecolor='black')
# Left side: Moving targets
ax_mov = fig.add_subplot(121, projection='polar', facecolor='black')
# Right side: Stationary targets
ax_stat = fig.add_subplot(122, projection='polar', facecolor='black')

for ax, title in zip([ax_mov, ax_stat], ["MOVING (Cars)", "STATIC (Vibration/Obstacles)"]):
    ax.set_title(title, color='white', pad=20)
    ax.set_yticklabels([])
    ax.set_xticklabels([])
    ax.set_ylim(0, 9)
    ax.grid(color='#222222')

theta = np.linspace(0, 2 * np.pi, 100)
mov_rings = [ax_mov.fill_between(theta, i, i+1, facecolor='blue', alpha=0.1) for i in range(9)]
stat_rings = [ax_stat.fill_between(theta, i, i+1, facecolor='green', alpha=0.1) for i in range(9)]

def update(frame):
    if ser.in_waiting > 0:
        try:
            line = ser.readline().decode('utf-8').strip()
            if line.startswith("RADAR:"):
                # Split moving and stationary groups
                parts = line.split(":")[1].split("|")
                m_energies = [int(v) for v in parts[0].split(",")]
                s_energies = [int(v) for v in parts[1].split(",")]

                # Update Moving Rings (Left)
                for i, en in enumerate(m_energies):
                    alpha = max(0.1, en / 100.0)
                    mov_rings[i].set_alpha(alpha)
                    mov_rings[i].set_facecolor('red' if en > 50 else 'cyan')

                # Update Stationary Rings (Right)
                for i, en in enumerate(s_energies):
                    alpha = max(0.1, en / 100.0)
                    stat_rings[i].set_alpha(alpha)
                    stat_rings[i].set_facecolor('yellow' if en > 50 else 'green')
        except:
            pass
    return mov_rings + stat_rings

ani = FuncAnimation(fig, update, interval=30, blit=False)
plt.tight_layout()
plt.show()
ser.close()
