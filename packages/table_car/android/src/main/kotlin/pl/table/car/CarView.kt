package pl.table.car

import org.json.JSONArray
import org.json.JSONObject

/** Opis ekranu samochodu z Table for employees (`CarView` w `table_car.dart`). */
internal class CarView(state: JSONObject?) {
    val stops: List<CarStop> = state?.optJSONArray("stops").objects().map(::CarStop)
    val rows: List<CarRow> = state?.optJSONArray("rows").objects().map(::CarRow)

    /** Adres lokalu, do którego dostawca wraca. */
    val returnTo: String? = state?.text("returnTo")
}

/** Jedna dostawa: wiersze jej ekranu i skrót na listę. */
internal class CarStop(json: JSONObject) {
    val id: String = json.text("id").orEmpty()
    val address: String = json.text("address").orEmpty()
    val phone: String = json.text("phone").orEmpty()
    val rows: List<CarRow> = json.optJSONArray("rows").objects().map(::CarRow)
    val summary: CarRow = CarRow(json.optJSONObject("summary") ?: JSONObject())
}

/** Wiersz: ikona i stan w kolorze `tone`, duży tytuł, zwykłe linie. */
internal class CarRow(
    val icon: String,
    val title: String,
    val tone: String,
    val status: String? = null,
    val lines: List<String> = emptyList(),
) {
    constructor(json: JSONObject) : this(
        icon = json.text("icon").orEmpty(),
        title = json.text("title") ?: "—",
        tone = json.text("tone").orEmpty(),
        status = json.text("status"),
        lines = json.optJSONArray("lines").let { array ->
            (0 until (array?.length() ?: 0)).map { array!!.optString(it) }.filter { it.isNotBlank() }
        },
    )
}

private fun JSONArray?.objects(): List<JSONObject> =
    if (this == null) emptyList() else (0 until length()).mapNotNull(::optJSONObject)

/** Pole tekstowe albo null (brak, puste i `null` z JSON-a). */
private fun JSONObject.text(key: String): String? =
    if (isNull(key)) null else optString(key).trim().ifEmpty { null }
