use openfood::{
    BatchItem, Food, FoodProvider, Gtin, ProviderCapabilities, SdkError, async_trait,
    provider::{
        ProviderBarcodeResult, ProviderCursor, ProviderLimits, ProviderOptions, ProviderSearchPage,
        ProviderSearchRequest,
    },
};
use openfood_provider_wire::{
    javascript::{decode, encode},
    operation::{
        CallOptions, ProviderCall, ProviderCallPacket, ProviderReply, ProviderReplyPacket,
    },
};

use crate::bridge_callback::{HostCallback, parse_error};

pub(crate) struct HostProvider<C> {
    pub(crate) id: String,
    pub(crate) capabilities: ProviderCapabilities,
    pub(crate) limits: ProviderLimits,
    pub(crate) callback: C,
}

impl<C: HostCallback> HostProvider<C> {
    async fn call(
        &self,
        call: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        let packet = ProviderCallPacket::new(call, CallOptions::from(options));
        let request = encode(&packet).map_err(parse_error)?;
        let reply = self.callback.invoke(request, &options.cancellation).await?;
        let reply: ProviderReplyPacket = decode(&reply).map_err(parse_error)?;
        reply.into_result()
    }
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl<C: HostCallback> FoodProvider for HostProvider<C> {
    fn id(&self) -> &str {
        &self.id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.capabilities
    }

    fn limits(&self) -> ProviderLimits {
        self.limits.clone()
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let reply = self
            .call(
                ProviderCall::Search {
                    query: request.query.clone(),
                    page_size: request.page_size,
                    cursor: request
                        .cursor
                        .as_ref()
                        .map(|cursor| cursor.as_str().to_owned()),
                    filters: request.filters.clone(),
                },
                options,
            )
            .await?;
        let ProviderReply::Search {
            foods,
            total_count,
            next_cursor,
            partial_error,
        } = reply
        else {
            return Err(parse_error(()));
        };
        Ok(ProviderSearchPage {
            foods,
            total_count,
            next_cursor: next_cursor.map(ProviderCursor::new),
            partial_error,
        })
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let reply = self
            .call(ProviderCall::Barcode { gtin: gtin.clone() }, options)
            .await?;
        let ProviderReply::Barcode {
            foods,
            partial_error,
        } = reply
        else {
            return Err(parse_error(()));
        };
        Ok(ProviderBarcodeResult {
            foods,
            partial_error,
        })
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let reply = self
            .call(
                ProviderCall::Id {
                    external_id: external_id.to_owned(),
                },
                options,
            )
            .await?;
        let ProviderReply::Id { food } = reply else {
            return Err(parse_error(()));
        };
        Ok(food.map(|food| *food))
    }

    async fn get_batch(
        &self,
        external_ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        let reply = self
            .call(
                ProviderCall::Batch {
                    external_ids: external_ids.to_vec(),
                },
                options,
            )
            .await?;
        let ProviderReply::Batch { items } = reply else {
            return Err(parse_error(()));
        };
        Ok(items)
    }
}
