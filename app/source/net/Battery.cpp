#include "Battery.hpp"

#include <3ds.h>

namespace Battery {

Status read() {
	Status s{false, -1, false};

	// MCU::HWC gives an exact 0-100 register; PTM only gives a coarse 0-5 scale, so prefer MCU
	// when it's available (same approach RvtA already uses on hardware).
	bool haveMcu = false;
	if (R_SUCCEEDED(mcuHwcInit())) {
		u8 d[4];
		if (R_SUCCEEDED(MCUHWC_ReadRegister(0x0A, d, sizeof d))) {
			s.pct = d[1] > 100 ? 100 : d[1];
			s.ok = true;
			haveMcu = true;
		}
		mcuHwcExit();
	}

	if (R_SUCCEEDED(ptmuInit())) {
		if (!haveMcu) {
			u8 v = 0;
			if (R_SUCCEEDED(PTMU_GetBatteryLevel(&v))) {
				s.pct = v > 5 ? 100 : v * 20; // coarse 0-5 scale
				s.ok = true;
			}
		}
		u8 chg = 0;
		if (R_SUCCEEDED(PTMU_GetBatteryChargeState(&chg))) s.charging = chg != 0;
		ptmuExit();
	}

	return s;
}

} // namespace Battery
