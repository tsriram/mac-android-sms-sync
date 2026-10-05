package com.smsync.models

data class Contact(
    val name: String,
    val number: String,
    val aliases: List<String> = emptyList()
)
