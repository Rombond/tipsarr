package com.brebond.tipsarr.core.support

import androidx.compose.foundation.background
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette

/** Width of a screen's content area (the iOS `ContentWidth`): phone column, one wide column (tablet portrait), two columns (landscape). */
enum class ContentWidth {
    Compact, Regular, Wide;

    companion object {
        fun of(width: Dp): ContentWidth = if (width < 620.dp) Compact else if (width < 900.dp) Regular else Wide
    }
}

/**
 * How deep a column sits in a multi-column layout (the iOS `ColumnTier`): each tier paints its own
 * background, so neighbouring columns read apart without a divider between them.
 */
enum class ColumnTier {
    Primary, Secondary, Tertiary;

    /** The background the tier paints: the app background for [Primary], recessed tones for the others. */
    @Composable
    fun color(): Color {
        val dark = Tokens.palette.bg.luminance() < 0.5f
        return when (this) {
            Primary -> Tokens.palette.bg
            Secondary -> if (dark) Color(0xFF171717) else Color(0xFFF5F5F5)
            Tertiary -> if (dark) Color(0xFF262626) else Color(0xFFEBEBEB)
        }
    }
}

/** Paints the [ColumnTier] background of a column (the iOS `columnBackground`). */
@Composable
fun Modifier.columnBackground(tier: ColumnTier): Modifier = background(tier.color())
