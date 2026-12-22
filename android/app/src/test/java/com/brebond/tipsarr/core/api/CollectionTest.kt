package com.brebond.tipsarr.core.api

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The collection models: JSON decoding (including absent optional fields) and the counting/released rules. */
class CollectionTest {
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    private fun part(tmdbId: Int, availability: String? = null, requestStatus: String? = null, releaseDate: String? = null) = buildString {
        append("""{"type":"movie","tmdbId":$tmdbId,"title":"Film $tmdbId"""")
        availability?.let { append(""","availability":"$it"""") }
        requestStatus?.let { append(""","requestStatus":"$it"""") }
        releaseDate?.let { append(""","releaseDate":"$it"""") }
        append("}")
    }

    @Test fun collectionDetailDecodes() {
        val detail = json.decodeFromString(
            CollectionDetail.serializer(),
            """{"id":10,"name":"The Thing Collection","overview":"Films.","posterPath":"/p.jpg","backdropPath":"/b.jpg",""" +
                """"parts":[${part(1, "available")},${part(2, "none", "pending")},${part(3)}]}""",
        )
        assertEquals(10, detail.id)
        assertEquals("The Thing Collection", detail.name)
        assertEquals("Films.", detail.overview)
        assertEquals("/p.jpg", detail.posterPath)
        assertEquals("/b.jpg", detail.backdropPath)
        assertEquals(3, detail.parts.size)
        assertEquals(2, detail.parts[1].tmdbId)
    }

    @Test fun optionalFieldsMayBeAbsent() {
        val detail = json.decodeFromString(CollectionDetail.serializer(), """{"id":7,"name":"Solo films"}""")
        assertEquals(7, detail.id)
        assertNull(detail.overview)
        assertNull(detail.posterPath)
        assertNull(detail.backdropPath)
        assertEquals(emptyList<MediaItem>(), detail.parts)
        // With no parts at all, nothing is available, requested or missing.
        assertEquals(0, detail.available().size)
        assertEquals(0, detail.requested().size)
        assertEquals(0, detail.missing().size)
    }

    @Test fun countsFollowAvailabilityAndRequestStatus() {
        val detail = CollectionDetail(
            id = 1, name = "n",
            parts = listOf(
                MediaItem(MediaType.Movie, 1, "In the library", availability = Availability.Available),
                MediaItem(MediaType.Movie, 2, "Library but also asked", availability = Availability.Available, requestStatus = RequestStatus.Pending),
                MediaItem(MediaType.Movie, 3, "Asked", requestStatus = RequestStatus.Pending),
                MediaItem(MediaType.Movie, 4, "Approved", requestStatus = RequestStatus.Approved),
                MediaItem(MediaType.Movie, 5, "Nothing yet"),
            ),
        )
        // Available wins over requested: a part in the library is not "requested" even with an open request.
        assertEquals(listOf(1, 2), detail.available().map { it.tmdbId })
        assertEquals(listOf(3, 4), detail.requested().map { it.tmdbId })
        assertEquals(listOf(5), detail.missing().map { it.tmdbId })
        // Partial counts as not available: it is still missing unless a request is open.
        val partial = CollectionDetail(
            id = 1, name = "n",
            parts = listOf(
                MediaItem(MediaType.Movie, 6, "Partial, asked", availability = Availability.Partial, requestStatus = RequestStatus.Approved),
                MediaItem(MediaType.Movie, 7, "Partial, nothing", availability = Availability.Partial),
            ),
        )
        assertEquals(0, partial.available().size)
        assertEquals(listOf(6), partial.requested().map { it.tmdbId })
        assertEquals(listOf(7), partial.missing().map { it.tmdbId })
    }

    @Test fun releasedMeansKnownDateNotLaterThanToday() {
        assertTrue(isReleased("1982-06-25", "2026-07-17"))
        assertTrue(isReleased("2026-07-17", "2026-07-17")) // the release date itself counts
        assertFalse(isReleased("2026-07-18", "2026-07-17"))
        assertFalse(isReleased(null, "2026-07-17"))
        assertFalse(isReleased("", "2026-07-17"))
    }

    @Test fun requestBodyOmitsUnsetOverrides() {
        val body = CollectionRequestBody(listOf(1, 2))
        assertEquals("""{"tmdbIds":[1,2]}""", json.encodeToString(CollectionRequestBody.serializer(), body))
        val full = CollectionRequestBody(listOf(1, 2), 4, "/movies")
        assertEquals("""{"tmdbIds":[1,2],"qualityProfileId":4,"rootFolder":"/movies"}""", json.encodeToString(CollectionRequestBody.serializer(), full))
    }

    @Test fun requestResultDecodesRequestedAndSkipped() {
        val result = json.decodeFromString(
            CollectionRequestResult.serializer(),
            """{"requested":[{"id":"r1","type":"movie","tmdbId":1,"title":"Film 1","status":"pending"}],""" +
                """"skipped":[{"tmdbId":2,"title":"Film 2","code":"no_library","message":"No library"}]}""",
        )
        assertEquals(1, result.requested.size)
        assertEquals(1, result.requested[0].tmdbId)
        assertEquals(1, result.skipped.size)
        assertEquals("no_library", result.skipped[0].code)
        assertEquals("No library", result.skipped[0].message)
        // A result without the lists still decodes.
        val empty = json.decodeFromString(CollectionRequestResult.serializer(), "{}")
        assertEquals(0, empty.requested.size)
        assertEquals(0, empty.skipped.size)
    }

    @Test fun mediaDetailCollectionFieldsAreOptional() {
        val withCollection = json.decodeFromString(
            MediaDetail.serializer(),
            """{"tmdbId":1,"title":"The Thing","type":"movie","collectionId":10,"collectionName":"The Thing Collection","collectionBackdropPath":"/b.jpg"}""",
        )
        assertEquals(10, withCollection.collectionId)
        assertEquals("The Thing Collection", withCollection.collectionName)
        assertEquals("/b.jpg", withCollection.collectionBackdropPath)

        // A standalone film sends no collection fields at all.
        val alone = json.decodeFromString(MediaDetail.serializer(), """{"tmdbId":2,"title":"Other","type":"movie"}""")
        assertNull(alone.collectionId)
        assertNull(alone.collectionName)
        assertNull(alone.collectionBackdropPath)
    }
}