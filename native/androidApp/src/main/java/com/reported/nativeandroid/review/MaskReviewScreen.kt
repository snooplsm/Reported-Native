package com.reported.nativeandroid.review

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.reported.nativeandroid.R
import com.reported.nativeandroid.di.AppGraph
import com.reported.nativeandroid.app.UdfStore
import com.reported.shared.reports.MaskReviewPhoto
import com.reported.shared.reports.MaskReviewCandidate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal data class ReviewMask(val candidate: MaskReviewCandidate, val pixels: Bitmap, val overlay: Bitmap)
internal data class ReviewState(
    val photos: List<MaskReviewPhoto> = emptyList(), val thumbnails: Map<String, Bitmap> = emptyMap(),
    val cursor: String = "", val hasMore: Boolean = false, val photo: MaskReviewPhoto? = null,
    val image: Bitmap? = null, val masks: List<ReviewMask> = emptyList(),
    val selected: Set<String> = emptySet(), val complaint: String = "blocked_bike_lane",
    val loading: Boolean = false, val error: String? = null
)
internal sealed interface ReviewAction {
    data object Load: ReviewAction
    data object More: ReviewAction
    data object Back: ReviewAction
    data object Save: ReviewAction
    data class Open(val id: String): ReviewAction
    data class Toggle(val id: String): ReviewAction
    data class Complaint(val label: String): ReviewAction
}
internal class MaskReviewViewModel: ViewModel(), UdfStore<ReviewState, ReviewAction> {
    private val client = AppGraph.shared.maskReview
    private val mutable = MutableStateFlow(ReviewState())
    override val state = mutable.asStateFlow()
    override fun onAction(action: ReviewAction) {
        when(action) {
            is ReviewAction.Toggle -> mutable.update { it.copy(selected = if(action.id in it.selected) it.selected-action.id else it.selected+action.id) }
            is ReviewAction.Complaint -> mutable.update { it.copy(complaint=action.label) }
            ReviewAction.Back -> mutable.update { it.copy(photo=null,image=null,masks=emptyList(),selected=emptySet(),error=null) }
            else -> viewModelScope.launch {
                if(mutable.value.loading) return@launch
                mutable.update { it.copy(loading=true,error=null) }
                try {
                    when(action) {
                        ReviewAction.Load, ReviewAction.More -> {
                            val cursor=if(action==ReviewAction.More) mutable.value.cursor else ""
                            val feed=client.feed(cursor)
                            val images=withContext(Dispatchers.IO) {
                                feed.items.associate { photo ->
                                    val bytes=client.asset("/v1/review/items/${photo.id}/thumbnail")
                                    photo.id to BitmapFactory.decodeByteArray(bytes,0,bytes.size)
                                }.filterValues { it!=null }.mapValues { it.value!! }
                            }
                            mutable.update { it.copy(photos=if(cursor.isEmpty()) feed.items else it.photos+feed.items,
                                thumbnails=it.thumbnails+images,cursor=feed.nextCursor?.toString().orEmpty(),hasMore=feed.nextCursor!=null) }
                        }
                        is ReviewAction.Open -> {
                            val photo=client.photo(action.id)
                            val bytes=client.asset(photo.imageUrl)
                            val image=withContext(Dispatchers.IO) { BitmapFactory.decodeByteArray(bytes,0,bytes.size) }
                            val masks=withContext(Dispatchers.IO) { photo.masks.map { candidate ->
                                val data=client.asset(candidate.maskUrl)
                                val bitmap=BitmapFactory.decodeByteArray(data,0,data.size)
                                val colors=IntArray(bitmap.width*bitmap.height)
                                bitmap.getPixels(colors,0,bitmap.width,0,0,bitmap.width,bitmap.height)
                                val tint=if(candidate.label=="vehicle") 0xffff6eaa.toInt() else 0xff32d2a5.toInt()
                                for(i in colors.indices) colors[i]=if((colors[i] and 255)>127) tint else 0
                                val overlay=Bitmap.createBitmap(colors,bitmap.width,bitmap.height,Bitmap.Config.ARGB_8888)
                                ReviewMask(candidate,bitmap,overlay)
                            } }
                            mutable.update { it.copy(photo=photo,image=image,masks=masks,selected=emptySet(),
                                complaint=photo.scores.maxByOrNull { it.value }?.key ?: "blocked_crosswalk") }
                        }
                        ReviewAction.Save -> {
                            val current=mutable.value
                            client.save(current.photo!!.id,current.complaint,current.selected.toList())
                            mutable.update { it.copy(photos=it.photos.filterNot { p -> p.id==current.photo.id },
                                photo=null,image=null,masks=emptyList(),selected=emptySet()) }
                        }
                        else -> Unit
                    }
                } catch(error: Exception) {
                    mutable.update { it.copy(error=error.message ?: "Unable to load review photos.") }
                } finally { mutable.update { it.copy(loading=false) } }
            }
        }
    }
}

@Composable
internal fun MaskReviewScreen(onClose: () -> Unit, vm: MaskReviewViewModel = viewModel()) {
    val state by vm.state.collectAsState()
    LaunchedEffect(Unit) { vm.onAction(ReviewAction.Load) }
    Column(Modifier.fillMaxSize().padding(12.dp)) {
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween) {
            TextButton(onClick={ if(state.photo!=null) vm.onAction(ReviewAction.Back) else onClose() }) { Text(stringResource(R.string.action_back)) }
            Text(stringResource(R.string.review_photos),style=MaterialTheme.typography.titleLarge)
            TextButton(onClick={vm.onAction(ReviewAction.Load)},enabled=!state.loading&&state.photo==null) { Text(stringResource(R.string.review_refresh)) }
        }
        if(state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        state.error?.let { Text(it,color=MaterialTheme.colorScheme.error) }
        val photo=state.photo
        val image=state.image
        if(photo!=null&&image!=null) {
            val target=if(state.complaint=="blocked_bike_lane") "bike_lane" else "crosswalk"
            val roles=state.masks.filter { it.candidate.id in state.selected }.map { it.candidate.label }
            Box(Modifier.fillMaxWidth().weight(1f)) {
                Canvas(Modifier.fillMaxSize().pointerInput(state.masks,state.selected) {
                    detectTapGestures { tap ->
                        val scale=minOf(size.width.toFloat()/image.width,size.height.toFloat()/image.height)
                        val x=((tap.x-(size.width-image.width*scale)/2)/scale).toInt()
                        val y=((tap.y-(size.height-image.height*scale)/2)/scale).toInt()
                        if(x in 0 until image.width && y in 0 until image.height) {
                            state.masks.filter { (it.pixels.getPixel(x,y) and 255)>127 }
                                .sortedWith(compareByDescending<ReviewMask> { it.candidate.id in state.selected }.thenByDescending { it.candidate.confidence })
                                .firstOrNull()?.let { vm.onAction(ReviewAction.Toggle(it.candidate.id)) }
                        }
                    }
                }) {
                    val scale=minOf(size.width/image.width,size.height/image.height)
                    val width=(image.width*scale).toInt();val height=(image.height*scale).toInt()
                    val offset=androidx.compose.ui.unit.IntOffset(((size.width-width)/2).toInt(),((size.height-height)/2).toInt())
                    val dest=androidx.compose.ui.unit.IntSize(width,height)
                    drawImage(image.asImageBitmap(),dstOffset=offset,dstSize=dest)
                    state.masks.forEach { mask -> drawImage(mask.overlay.asImageBitmap(),dstOffset=offset,dstSize=dest,
                        alpha=if(mask.candidate.id in state.selected) .65f else .12f) }
                }
            }
            Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                state.masks.forEach { mask -> FilterChip(selected=mask.candidate.id in state.selected,
                    onClick={vm.onAction(ReviewAction.Toggle(mask.candidate.id))},label={Text("${mask.candidate.prompt} ${(mask.candidate.confidence*100).toInt()}%")}) }
            }
            Row {
                FilterChip(selected=state.complaint=="blocked_bike_lane",onClick={vm.onAction(ReviewAction.Complaint("blocked_bike_lane"))},label={Text(stringResource(R.string.review_bike_lane))})
                Spacer(Modifier.width(6.dp))
                FilterChip(selected=state.complaint=="blocked_crosswalk",onClick={vm.onAction(ReviewAction.Complaint("blocked_crosswalk"))},label={Text(stringResource(R.string.review_crosswalk))})
            }
            Button(onClick={vm.onAction(ReviewAction.Save)},enabled=!state.loading&&"vehicle" in roles&&target in roles,modifier=Modifier.fillMaxWidth()) { Text(stringResource(R.string.review_save)) }
        } else {
            LazyColumn(Modifier.weight(1f)) {
                if(state.photos.isEmpty()&&!state.loading) item { Text(stringResource(R.string.review_empty)) }
                items(state.photos,key={it.id}) { item -> state.thumbnails[item.id]?.let { bitmap ->
                    Image(bitmap.asImageBitmap(),contentDescription=stringResource(R.string.review_photos),
                        modifier=Modifier.fillMaxWidth().padding(vertical=6.dp).clickable(enabled=!state.loading) { vm.onAction(ReviewAction.Open(item.id)) })
                } }
                if(state.hasMore) item { TextButton(onClick={vm.onAction(ReviewAction.More)},enabled=!state.loading) { Text(stringResource(R.string.review_more)) } }
            }
        }
    }
}
