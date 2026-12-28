package pl.table.car

import android.content.Intent
import android.net.Uri
import android.text.SpannableString
import android.text.Spanned
import androidx.annotation.DrawableRes
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.model.ForegroundCarColorSpan
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

/**
 * Stały tytuł pierwszego ekranu. Android Auto liczy nowy tytuł albo inny szablon jako kolejny krok kierowcy i po
 * piątym zamyka aplikację, więc kolejka, kurs i powrót do lokalu to ten sam ekran z innymi wierszami.
 */
private const val HOME_TITLE = "Dostawy"

/** Od tego poziomu Car API główny przycisk może się wyróżniać. */
private const val PRIMARY_ACTION_API = 4

/** Od tego poziomu samochód mówi, ile wierszy pokaże. */
private const val CONSTRAINTS_API = 2

/** Kolory z motywu Table: do jasnego i do ciemnego ekranu samochodu. */
private val ACCENT = CarColor.createCustom(0xFF007A5C.toInt(), 0xFF00F8B9.toInt())
private val INFO = CarColor.createCustom(0xFF1D4ED8.toInt(), 0xFF60A5FA.toInt())
private val PENDING = CarColor.createCustom(0xFF9A5B00.toInt(), 0xFFFFB547.toInt())

/** Tło głównego przycisku: ciemniejsza zieleń w obu motywach, bo napis na nim jest biały. */
private val PRIMARY_BUTTON = CarColor.createCustom(0xFF007A5C.toInt(), 0xFF007A5C.toInt())

/** Zanim telefon poda pierwszy stan. */
private val NO_STATE = CarRow(
    icon = "shift",
    title = "Zacznij zmianę w telefonie",
    tone = "accent",
    lines = listOf("Otwórz Table for employees i zeskanuj kod w lokalu."),
)

/** Ekran, który odświeża się sam po każdej zmianie kursów w telefonie. */
internal abstract class CourseScreen(carContext: CarContext) : Screen(carContext) {
    private val listener: () -> Unit = { onView(view) }

    protected val view: CarView get() = CarView(CourseStore.load(carContext))

    init {
        CourseStore.listen(listener)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) = CourseStore.unlisten(listener)
        })
    }

    /** Nowy stan kursów. */
    protected open fun onView(view: CarView) = invalidate()

    protected fun row(data: CarRow): Row.Builder {
        val color = when (data.tone) {
            "accent" -> ACCENT
            "info" -> INFO
            "pending" -> PENDING
            else -> CarColor.DEFAULT
        }
        val row = Row.Builder()
            .setTitle(data.title)
            .setImage(icon(rowIcon(data.icon), color), Row.IMAGE_TYPE_ICON)
        val status = data.status?.let { text ->
            SpannableString(text).apply {
                setSpan(ForegroundCarColorSpan.create(color), 0, length, Spanned.SPAN_INCLUSIVE_INCLUSIVE)
            }
        }
        (listOfNotNull(status) + data.lines).take(2).forEach(row::addText)
        return row
    }

    /** Ile wierszy przyjmie samochód. Najstarsze (Car API 1) nie umieją odpowiedzieć: wtedy [default]. */
    protected fun limit(type: Int, default: Int): Int =
        if (carContext.carAppApiLevel < CONSTRAINTS_API) {
            default
        } else {
            carContext.getCarService(ConstraintManager::class.java).getContentLimit(type)
        }

    // Header (nowsza droga) wymaga Car API 7, a te metody działają w każdym aucie.
    @Suppress("DEPRECATION")
    protected fun pane(
        title: String,
        header: Action,
        rows: List<CarRow>,
        actions: List<Action>,
        strip: ActionStrip? = null,
    ): Template {
        val limit = limit(ConstraintManager.CONTENT_LIMIT_TYPE_PANE, 4)
        val pane = Pane.Builder()
        rows.take(limit).forEach { pane.addRow(row(it).build()) }
        actions.forEach(pane::addAction)
        return PaneTemplate.Builder(pane.build())
            .setTitle(title)
            .setHeaderAction(header)
            .apply { strip?.let(::setActionStrip) }
            .build()
    }

    /** „Nawiguj” (nawigacja w aucie) i „Zadzwoń”. Etap kursu zmienia się tylko na telefonie, nie w czasie jazdy. */
    protected fun actions(stop: CarStop): List<Action> = listOfNotNull(
        navigate("Nawiguj", stop.address).takeIf { stop.address.isNotEmpty() },
        Action.Builder()
            .setTitle("Zadzwoń")
            .setIcon(icon(R.drawable.table_car_call, CarColor.DEFAULT))
            .setOnClickListener {
                open(Intent.ACTION_DIAL, "tel:" + stop.phone.replace(" ", ""), "Nie udało się zadzwonić")
            }
            .build()
            .takeIf { stop.phone.isNotEmpty() },
    )

    protected fun navigate(title: String, address: String): Action {
        val action = Action.Builder()
            .setTitle(title)
            .setIcon(icon(R.drawable.table_car_navigate, CarColor.DEFAULT))
            .setBackgroundColor(PRIMARY_BUTTON)
            .setOnClickListener {
                open(CarContext.ACTION_NAVIGATE, "geo:0,0?q=" + Uri.encode(address), "Nie udało się otworzyć nawigacji")
            }
        if (carContext.carAppApiLevel >= PRIMARY_ACTION_API) action.setFlags(Action.FLAG_PRIMARY)
        return action.build()
    }

    private fun open(action: String, uri: String, problem: String) {
        runCatching { carContext.startCarApp(Intent(action, Uri.parse(uri))) }
            .onFailure { CarToast.makeText(carContext, problem, CarToast.LENGTH_LONG).show() }
    }

    private fun icon(@DrawableRes id: Int, color: CarColor): CarIcon =
        CarIcon.Builder(IconCompat.createWithResource(carContext, id)).setTint(color).build()

    @DrawableRes
    private fun rowIcon(name: String): Int = when (name) {
        "address" -> R.drawable.table_car_address
        "cooking" -> R.drawable.table_car_cooking
        "pickup" -> R.drawable.table_car_pickup
        "restaurant" -> R.drawable.table_car_restaurant
        "cash" -> R.drawable.table_car_cash
        "card" -> R.drawable.table_car_card
        "paid" -> R.drawable.table_car_paid
        "customer" -> R.drawable.table_car_customer
        "shift" -> R.drawable.table_car_shift
        else -> R.drawable.table_car_moped
    }
}

/**
 * Pierwszy ekran: najbliższa dostawa (adres, etap, płatność, klient) z dużymi „Nawiguj” i „Zadzwoń”, a przy kilku
 * u góry „Wszystkie (3)”. Bez dostaw miejsce w kolejce albo powrót do lokalu.
 */
internal class HomeScreen(carContext: CarContext) : CourseScreen(carContext) {
    override fun onGetTemplate(): Template {
        val view = view
        val stop = view.stops.firstOrNull()
            ?: return pane(
                HOME_TITLE,
                Action.APP_ICON,
                view.rows.ifEmpty { listOf(NO_STATE) },
                listOfNotNull(view.returnTo?.let { navigate("Nawiguj do lokalu", it) }),
            )
        val all = if (view.stops.size < 2) {
            null
        } else {
            ActionStrip.Builder()
                .addAction(
                    Action.Builder()
                        .setTitle("Wszystkie (${view.stops.size})")
                        .setOnClickListener { screenManager.push(StopsScreen(carContext)) }
                        .build(),
                )
                .build()
        }
        return pane(HOME_TITLE, Action.APP_ICON, stop.rows, actions(stop), all)
    }
}

/** Wszystkie dostawy po kolei. Stuknięcie otwiera wybraną. */
internal class StopsScreen(carContext: CarContext) : CourseScreen(carContext) {
    override fun onView(view: CarView) {
        // Została jedna dostawa: wystarczy pierwszy ekran.
        if (view.stops.size < 2) screenManager.remove(this) else invalidate()
    }

    @Suppress("DEPRECATION")
    override fun onGetTemplate(): Template {
        val limit = limit(ConstraintManager.CONTENT_LIMIT_TYPE_LIST, 6)
        val list = ItemList.Builder()
        view.stops.take(limit).forEach { stop ->
            list.addItem(
                row(stop.summary)
                    .setBrowsable(true)
                    .setOnClickListener { screenManager.push(StopScreen(carContext, stop)) }
                    .build(),
            )
        }
        return ListTemplate.Builder()
            .setTitle("Wszystkie dostawy")
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Wybrana dostawa z listy. */
internal class StopScreen(carContext: CarContext, private var stop: CarStop) : CourseScreen(carContext) {
    override fun onView(view: CarView) {
        val current = view.stops.find { it.id == stop.id }
        // Dostarczona albo oddana: wraca do poprzedniego ekranu.
        if (current == null) {
            screenManager.remove(this)
        } else {
            stop = current
            invalidate()
        }
    }

    override fun onGetTemplate(): Template = pane("Dostawa", Action.BACK, stop.rows, actions(stop))
}
