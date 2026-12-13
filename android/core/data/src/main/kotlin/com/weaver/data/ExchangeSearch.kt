package com.weaver.data

import androidx.room.Entity
import androidx.room.Fts4
import androidx.room.FtsOptions
import androidx.room.migration.AutoMigrationSpec
import androidx.sqlite.db.SupportSQLiteDatabase

@Fts4(contentEntity = StoredExchange::class, tokenizer = FtsOptions.TOKENIZER_UNICODE61)
@Entity(tableName = "exchange_search")
internal data class ExchangeSearch(
    val url: String,
    val requestHeaders: String,
    val responseHeaders: String?,
)

internal class IndexExistingExchanges : AutoMigrationSpec {
    override fun onPostMigrate(db: SupportSQLiteDatabase) {
        db.execSQL("INSERT INTO exchange_search(exchange_search) VALUES('rebuild')")
    }
}

// Treat URL punctuation and FTS operators as ordinary search input.
private val word = Regex("[\\p{L}\\p{N}]+")
internal fun searchExpression(input: String): String =
    word.findAll(input.take(512)).take(32).joinToString(" ") { "\"${it.value}*\"" }
