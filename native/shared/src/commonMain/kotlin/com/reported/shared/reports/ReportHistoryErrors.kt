package com.reported.shared.reports

data class ReportHistoryFailure(val reason: String, val message: String)

/** Never place request URLs, exception text, response bodies or stack traces in UI state. */
object ReportHistoryErrors {
    private val httpStatus = Regex("(?:invalid:|\\):|HTTP(?: status)?[ :]+|response status(?: code)?[ :=]+)\\s*(\\d{3})\\b", RegexOption.IGNORE_CASE)

    fun describe(operation: String, technicalDescription: String): ReportHistoryFailure {
        val text = technicalDescription.lowercase()
        val status = httpStatus.find(technicalDescription)?.groupValues?.getOrNull(1)?.toIntOrNull()
        return when {
            status == 401 || "invalid session token" in text -> ReportHistoryFailure("session", "Your session has expired. Please sign in again.")
            status == 403 -> ReportHistoryFailure("permission", "You don't have permission to complete this action.")
            status != null && status >= 500 -> ReportHistoryFailure("server", "The report service is temporarily unavailable. Please try again shortly.")
            listOf("unknownhostexception", "unable to resolve host", "not connected to the internet", "network is unreachable", "no internet connection").any { it in text } ->
                ReportHistoryFailure("offline", "Check your internet connection and try again.")
            "timed out" in text || "timeoutexception" in text ->
                ReportHistoryFailure("timeout", "The request took too long. Please try again.")
            operation == "delete" && "only pending reports can be deleted" in text ->
                ReportHistoryFailure("not_pending", "Only pending reports can be deleted.")
            else -> ReportHistoryFailure("unknown", when (operation) {
                "delete" -> "Unable to delete this report. Please try again."
                "detail" -> "Unable to load this report. Please try again."
                else -> "Unable to load your reports. Please try again."
            })
        }
    }
}
