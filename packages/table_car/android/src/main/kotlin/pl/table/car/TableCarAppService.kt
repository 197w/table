package pl.table.car

import android.content.Intent
import android.content.pm.ApplicationInfo
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator

/** Wejście Android Auto: tworzy sesję z ekranem najbliższej dostawy. */
class TableCarAppService : CarAppService() {
    override fun createHostValidator(): HostValidator =
        // Wersja deweloperska przyjmuje każdy host (emulator DHU), wydanie tylko zaufane hosty Google.
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        } else {
            HostValidator.Builder(applicationContext)
                .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
                .build()
        }

    override fun onCreateSession(): Session = TableCarSession()
}

class TableCarSession : Session() {
    override fun onCreateScreen(intent: Intent): Screen = HomeScreen(carContext)
}
