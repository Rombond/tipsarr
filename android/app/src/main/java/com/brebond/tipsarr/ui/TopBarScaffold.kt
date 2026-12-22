package com.brebond.tipsarr.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.R
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette

/** A pushed screen: back button and an inline title over the app background. [onBack] is null when the screen is shown without a back button (e.g. a split-view page); [transparent] lets a caller paint its own column background. */
@Composable
fun TopBarScaffold(title: String, onBack: (() -> Unit)?, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}, transparent: Boolean = false, content: @Composable () -> Unit) {
    Column(modifier.fillMaxSize().then(if (transparent) Modifier else Modifier.background(Tokens.palette.bg))) {
        Row(
            Modifier.fillMaxWidth().statusBarsPadding()
                .padding(
                    // Without the back button the title takes the page gutter from the edge instead of the
                    // button's narrow start padding.
                    start = if (onBack == null) Tokens.Spacing.lg else Tokens.Spacing.xs,
                    top = Tokens.Spacing.xs, end = Tokens.Spacing.xs, bottom = Tokens.Spacing.xs,
                )
                // The button holds the bar at its 48 dp height; without it the title alone would shrink the
                // bar, so keep the height open to match.
                .heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (onBack != null) IconButton(onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.common_back), tint = Tokens.palette.fg) }
            Text(
                title, fontSize = Tokens.FontSize.headline, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).semantics { heading() },
            )
            actions()
        }
        Column(Modifier.weight(1f)) { content() }
    }
}
