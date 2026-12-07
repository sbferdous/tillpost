package org.tillpost.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** Home-screen Money widget: shop money, today's spending, and one-tap "+ Spent" / "+ Received".
 *  The app writes the numbers (and labels, in the chosen language) whenever Money loads; this only draws them. */
class MoneyWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { render(context, manager, it) }
    }

    companion object {
        const val PREFS = "tillpost_money_widget"
        const val EXTRA = "money_action"

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            manager.getAppWidgetIds(ComponentName(context, MoneyWidget::class.java)).forEach { render(context, manager, it) }
        }

        private fun render(context: Context, manager: AppWidgetManager, id: Int) {
            val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val masked = p.getBoolean("masked", false)
            val v = RemoteViews(context.packageName, R.layout.money_widget)
            v.setTextViewText(R.id.mw_label, p.getString("label", "Shop money"))
            v.setTextViewText(R.id.mw_balance, if (masked) "৳ ••••" else p.getString("balance", "Open Finance once"))
            v.setTextViewText(R.id.mw_today, if (masked) "" else p.getString("today", ""))
            v.setTextViewText(R.id.mw_updated, p.getString("updated", ""))
            v.setTextViewText(R.id.mw_spent, p.getString("spent", "+ Spent"))
            v.setTextViewText(R.id.mw_received, p.getString("received", "+ Received"))
            v.setOnClickPendingIntent(R.id.mw_root, open(context, "open", 1))
            v.setOnClickPendingIntent(R.id.mw_spent, open(context, "spent", 2))
            v.setOnClickPendingIntent(R.id.mw_received, open(context, "received", 3))
            manager.updateAppWidget(id, v)
        }

        private fun open(context: Context, action: String, code: Int): PendingIntent = PendingIntent.getActivity(
            context,
            code,
            Intent(context, MainActivity::class.java)
                .putExtra(EXTRA, action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
