#pragma once

namespace Battery {

struct Status {
	bool ok;       // false if neither battery service could be read
	int pct;       // 0-100, best available precision (MCU exact, or PTMU's 0-5 scale times 20)
	bool charging; // true if the charger is connected and charging
};

Status read();

} // namespace Battery
