package service

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	v4 "github.com/aws/aws-sdk-go-v2/aws/signer/v4"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/smithy-go"
	smithyhttp "github.com/aws/smithy-go/transport/http"
	"github.com/google/uuid"
)

const (
	immutableObjectCacheControl = "private, max-age=31536000, immutable"
	mutableObjectCacheControl   = "private, max-age=300"
	maxPresignExpiry            = 7 * 24 * time.Hour
	maxPresignCacheEntries      = 8192
)

type Object struct {
	client        *s3.Client
	presignClient *s3.PresignClient
	signer        s3.HTTPPresignerV4
	bucket        string
	urlExpiry     time.Duration
	now           func() time.Time
	cacheMu       sync.RWMutex
	cacheBucket   int64
	presignCache  map[string]string
}

type fixedTimePresigner struct {
	inner       s3.HTTPPresignerV4
	signingTime time.Time
}

func (p fixedTimePresigner) PresignHTTP(
	ctx context.Context,
	creds aws.Credentials,
	r *http.Request,
	payloadHash, service, region string,
	_ time.Time,
	optFns ...func(*v4.SignerOptions),
) (string, http.Header, error) {
	return p.inner.PresignHTTP(ctx, creds, r, payloadHash, service, region, p.signingTime, optFns...)
}

func NewObject(endpoint, externalEndpoint, accessKey, secretKey, bucket string, useSSL, externalUseSSL bool, urlExpiry time.Duration) (*Object, error) {
	client, err := newS3Client(endpoint, accessKey, secretKey, useSSL)
	if err != nil {
		return nil, err
	}
	extEndpoint := externalEndpoint
	if extEndpoint == "" {
		extEndpoint = endpoint
	}
	presignS3Client, err := newS3Client(extEndpoint, accessKey, secretKey, externalUseSSL)
	if err != nil {
		return nil, err
	}
	return &Object{
		client:        client,
		presignClient: s3.NewPresignClient(presignS3Client),
		signer:        v4.NewSigner(),
		bucket:        bucket,
		urlExpiry:     urlExpiry,
		now:           time.Now,
	}, nil
}

func newS3Client(endpoint, accessKey, secretKey string, useSSL bool) (*s3.Client, error) {
	transport := &http.Transport{
		Proxy: http.ProxyFromEnvironment,
		DialContext: (&net.Dialer{
			Timeout:   10 * time.Second,
			KeepAlive: 30 * time.Second,
		}).DialContext,
		MaxIdleConns:          64,
		MaxIdleConnsPerHost:   32,
		IdleConnTimeout:       2 * time.Minute,
		TLSHandshakeTimeout:   10 * time.Second,
		ExpectContinueTimeout: 1 * time.Second,
	}
	cfg, err := config.LoadDefaultConfig(context.Background(),
		config.WithRegion("us-east-1"),
		config.WithCredentialsProvider(credentials.NewStaticCredentialsProvider(accessKey, secretKey, "")),
		config.WithHTTPClient(&http.Client{Transport: transport}),
	)
	if err != nil {
		return nil, err
	}
	return s3.NewFromConfig(cfg, func(options *s3.Options) {
		options.BaseEndpoint = aws.String(s3EndpointURL(endpoint, useSSL))
		options.UsePathStyle = true
	}), nil
}

func s3EndpointURL(endpoint string, useSSL bool) string {
	if strings.HasPrefix(endpoint, "http://") || strings.HasPrefix(endpoint, "https://") {
		return endpoint
	}
	scheme := "http"
	if useSSL {
		scheme = "https"
	}
	return scheme + "://" + endpoint
}

func (o *Object) EnsureBucket(ctx context.Context) error {
	_, err := o.client.HeadBucket(ctx, &s3.HeadBucketInput{Bucket: aws.String(o.bucket)})
	if err == nil {
		return nil
	}
	if !isNotFound(err) {
		return err
	}
	_, err = o.client.CreateBucket(ctx, &s3.CreateBucketInput{Bucket: aws.String(o.bucket)})
	return err
}

func (o *Object) Put(ctx context.Context, key string, data []byte, contentType string) error {
	_, err := o.client.PutObject(ctx, &s3.PutObjectInput{
		Bucket:       aws.String(o.bucket),
		Key:          aws.String(key),
		Body:         bytes.NewReader(data),
		ContentType:  aws.String(contentType),
		CacheControl: aws.String(objectCacheControl(key)),
	})
	return err
}

func (o *Object) Get(ctx context.Context, key string) ([]byte, error) {
	obj, err := o.client.GetObject(ctx, &s3.GetObjectInput{
		Bucket: aws.String(o.bucket),
		Key:    aws.String(key),
	})
	if err != nil {
		return nil, err
	}
	defer obj.Body.Close()
	return io.ReadAll(obj.Body)
}

func (o *Object) GetIfExists(ctx context.Context, key string) ([]byte, bool, error) {
	data, err := o.Get(ctx, key)
	if err != nil {
		if isNotFound(err) {
			return nil, false, nil
		}
		return nil, false, err
	}
	return data, true, nil
}

func (o *Object) Remove(ctx context.Context, key string) error {
	_, err := o.client.DeleteObject(ctx, &s3.DeleteObjectInput{
		Bucket: aws.String(o.bucket),
		Key:    aws.String(key),
	})
	return err
}

func (o *Object) PresignedGet(ctx context.Context, key string) (string, error) {
	expires := o.urlExpiry
	var presigner s3.HTTPPresignerV4
	var bucketUnix int64
	cacheable := false
	if isImmutableObjectKey(key) {
		if bucket := presignTimeBucket(o.urlExpiry); bucket > 0 {
			now := time.Now
			if o.now != nil {
				now = o.now
			}
			signingTime := now().UTC().Truncate(bucket)
			bucketUnix = signingTime.Unix()
			cacheable = true
			o.cacheMu.RLock()
			if o.cacheBucket == bucketUnix {
				if cached, ok := o.presignCache[key]; ok {
					o.cacheMu.RUnlock()
					return cached, nil
				}
			}
			o.cacheMu.RUnlock()
			expires = min(o.urlExpiry+bucket, maxPresignExpiry)
			presigner = fixedTimePresigner{inner: o.signer, signingTime: signingTime}
		}
	}
	input := &s3.GetObjectInput{
		Bucket:               aws.String(o.bucket),
		Key:                  aws.String(key),
		ResponseCacheControl: aws.String(objectCacheControl(key)),
	}
	req, err := o.presignClient.PresignGetObject(ctx, input, func(options *s3.PresignOptions) {
		options.Expires = expires
		if presigner != nil {
			options.Presigner = presigner
		}
	})
	if err != nil {
		return "", err
	}
	if cacheable {
		o.cacheMu.Lock()
		if o.presignCache == nil || o.cacheBucket != bucketUnix || len(o.presignCache) >= maxPresignCacheEntries {
			o.presignCache = make(map[string]string, 256)
			o.cacheBucket = bucketUnix
		}
		o.presignCache[key] = req.URL
		o.cacheMu.Unlock()
	}
	return req.URL, nil
}

func isImmutableObjectKey(key string) bool {
	return strings.HasPrefix(key, "pins/")
}

func objectCacheControl(key string) string {
	if isImmutableObjectKey(key) {
		return immutableObjectCacheControl
	}
	return mutableObjectCacheControl
}

func presignTimeBucket(expiry time.Duration) time.Duration {
	switch {
	case expiry >= time.Hour:
		return 30 * time.Minute
	case expiry >= 10*time.Minute:
		return (expiry / 2).Truncate(time.Minute)
	default:
		return 0
	}
}

func isNotFound(err error) bool {
	var responseError *smithyhttp.ResponseError
	if errors.As(err, &responseError) && responseError.HTTPStatusCode() == http.StatusNotFound {
		return true
	}

	var apiError smithy.APIError
	if !errors.As(err, &apiError) {
		return false
	}
	switch apiError.ErrorCode() {
	case "NoSuchBucket", "NoSuchKey", "NoSuchObject", "NotFound":
		return true
	default:
		return false
	}
}

func PinKey(id uuid.UUID) string { return fmt.Sprintf("pins/%s.png", id) }

func PinPhotoKey(pinID, photoID uuid.UUID) string {
	return fmt.Sprintf("pins/%s/photos/%s.jpg", pinID, photoID)
}

func PinThumbnailKey(imageKey string) string {
	return imageKey + ".v2.thumbnail.jpg"
}

func supersededPinThumbnailKey(imageKey string) string {
	return imageKey + ".thumbnail.jpg"
}

func PinObjectKeysForCleanup(pinID uuid.UUID, photoKeys []string) []string {
	imageKeys := append([]string{PinKey(pinID)}, photoKeys...)
	objectKeys := make([]string, 0, len(imageKeys)*3)
	for _, imageKey := range imageKeys {
		objectKeys = append(objectKeys, imageKey, PinThumbnailKey(imageKey), supersededPinThumbnailKey(imageKey))
	}
	return objectKeys
}

func GroupPinKey(id uuid.UUID) string { return fmt.Sprintf("groups/%s/group_pin.png", id) }

func GroupProfileKey(id uuid.UUID, small bool) string {
	if small {
		return fmt.Sprintf("groups/%s/group_profile_small.png", id)
	}
	return fmt.Sprintf("groups/%s/group_profile.png", id)
}

func UserProfileKey(id uuid.UUID, small bool) string {
	if small {
		return fmt.Sprintf("users/%s/profile_small.png", id)
	}
	return fmt.Sprintf("users/%s/profile.png", id)
}
